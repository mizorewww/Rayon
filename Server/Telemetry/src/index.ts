// Rayon's telemetry ingest. docs/telemetry.md §4.3: no identifier, no IP
// and no User-Agent are ever read; each report is folded into daily
// aggregate counts and dropped. Only crash and hang items are kept as
// rows, for 90 days, to symbolicate.
import { dashboard, parseMinimumCount, type DashboardEnv } from "./dashboard";
import { batch, report, type Report } from "./schema";
import { signature } from "./signature";

export interface Env extends DashboardEnv {
  DB: D1Database;
  /** `wrangler secret put READ_SECRET`; the read endpoints are closed without it. */
  READ_SECRET?: string;
}

const maxBody = 256 * 1024;
/** Cells with fewer reports than this are left out of /v1/aggregates unless ?min= overrides it. */
const minimumCount = 10;
/** The Access-gated owner dashboard shows every cell by default (?min= can raise it). */
const dashboardMinimumCount = 1;
const crashRetentionDays = 90;

const json = (body: unknown, status = 200) =>
  new Response(JSON.stringify(body), { status, headers: { "content-type": "application/json" } });

const utcDay = (date = new Date()) => date.toISOString().slice(0, 10);
const daysAgo = (days: number) => utcDay(new Date(Date.now() - days * 86_400_000));

interface NonceSnapshot {
  channel: string;
  appVersion: string;
  os: string;
  rows: [string, string][];
}

interface NonceRow {
  nonce: string;
  day: string;
  snapshot: string | null;
}

/**
 * One row per (metric, bucket) the report counts in. Zeros and false are left
 * out, as they follow from the totals, except MetricKit's steps, where 0 is
 * the lowest step rather than nothing. Who reports (level, device class,
 * language, region) comes from daily reports only, so a crash report does not
 * count its device a second time that day.
 */
function metrics(r: Report): [string, string][] {
  const rows: [string, string][] = [["reports", r.usage ? "usage" : "diagnostics"]];
  const walk = (prefix: string, value: unknown, keepZero = false) => {
    if (typeof value === "object" && value !== null) {
      for (const [key, inner] of Object.entries(value)) walk(`${prefix}.${key}`, inner, keepZero || key === "metrics");
    } else if (typeof value === "number" && (value !== 0 || keepZero)) {
      rows.push([prefix, String(value)]);
    } else if (value === true) {
      rows.push([prefix, "true"]);
    } else if (typeof value === "string") {
      rows.push([prefix, value]);
    }
  };
  if (r.usage) {
    rows.push(
      ["schema", String(r.schema)],
      ["level", String(r.level)],
      ["deviceClass", r.deviceClass],
      ["language", r.language],
      ["regionGroup", r.regionGroup],
      ...derived(r.usage),
    );
    walk("usage", r.usage);
  }
  if (r.detail) walk("detail", r.detail);
  for (const d of r.diagnostics) rows.push(["diagnostics", d.kind]);
  rows.sort((a, b) => a[0].localeCompare(b[0]) || a[1].localeCompare(b[1]));
  return rows;
}

/** What only the whole report can tell, worked out before it is folded into separate counts. */
function derived(usage: NonNullable<Report["usage"]>): [string, string][] {
  const any = (counts: Record<string, number | undefined>) => Object.values(counts).some((n) => (n ?? 0) > 0);
  const rows: [string, string][] = [];
  // An engaged day: the app was used for something, not only left open (the menu bar keeps it running).
  // How many features it used, 5 standing for five or more.
  const used = [...Object.values(usage.counts), ...Object.values(usage.portForwardsStarted)].filter((n) => (n ?? 0) > 0).length;
  if (used > 0) rows.push(["derived.engaged", "true"], ["derived.featuresUsed", String(Math.min(used, 5))]);
  // Whether the person opened a connection that day, and whether one failed: over any transport, and over each.
  if ("connections" in usage) {
    const transports = Object.entries(usage.connections).map(([transport, outcomes = {}]) => ({ transport, outcomes }));
    const opened = transports.filter((t) => any(t.outcomes));
    const failed = opened.filter((t) => any({ ...t.outcomes, success: 0 }));
    for (const [metric, list] of [["derived.connectAttempted", opened], ["derived.connectFailed", failed]] as const) {
      if (list.length) rows.push([metric, "any"], ...list.map((t): [string, string] => [metric, t.transport]));
    }
  }
  return rows;
}

function diffSnapshots(prev: NonceSnapshot, next: NonceSnapshot) {
  type Change = { channel: string; appVersion: string; os: string; metric: string; bucket: string; delta: number };
  const changes = new Map<string, Change>();
  const add = (snapshot: NonceSnapshot, metric: string, bucket: string, delta: number) => {
    const { channel, appVersion, os } = snapshot;
    const key = `${channel}\0${appVersion}\0${os}\0${metric}\0${bucket}`;
    const entry = changes.get(key);
    if (entry) {
      entry.delta += delta;
    } else {
      changes.set(key, { channel, appVersion, os, metric, bucket, delta });
    }
  };
  for (const [metric, bucket] of prev.rows) add(prev, metric, bucket, -1);
  for (const [metric, bucket] of next.rows) add(next, metric, bucket, 1);
  return [...changes.values()].filter((c) => c.delta !== 0);
}

async function ingest(request: Request, env: Env): Promise<Response> {
  const length = Number(request.headers.get("content-length") ?? "0");
  if (length > maxBody) return json({ error: "too large" }, 413);
  const text = await request.text();
  if (text.length > maxBody) return json({ error: "too large" }, 413);
  let body: unknown;
  try {
    body = JSON.parse(text);
  } catch {
    return json({ error: "not JSON" }, 400);
  }
  const envelope = batch.safeParse(body);
  if (!envelope.success) return json({ error: "not a batch" }, 400);
  const parsed = envelope.data.reports.map((item) => report.safeParse(item));
  if (parsed.some((p) => !p.success)) return json({ error: "invalid report" }, 422);
  const reports = parsed.map((p) => p.data as Report);

  const uniqueNonces = [...new Set(reports.map((r) => r.nonce.toLowerCase()))];
  const placeholders = uniqueNonces.map(() => "?").join(", ");
  const existingRows = await env.DB.prepare(`SELECT nonce, day, snapshot FROM nonces WHERE nonce IN (${placeholders})`)
    .bind(...uniqueNonces)
    .all<NonceRow>();
  const knownNonces = new Map<string, { day: string; snapshot: string | null }>(
    existingRows.results.map((row) => [row.nonce, { day: row.day, snapshot: row.snapshot }]),
  );

  const today = utcDay();
  // Diagnostics-only reports stay strictly one-shot. Usage reports store the
  // day's bucketed snapshot on their single-day nonce so a later coalesced
  // update on the same day moves changed buckets in place (pinned to the
  // nonce's original day) without double-counting the day's report.
  const unseen = "WHERE NOT EXISTS (SELECT 1 FROM nonces WHERE nonce = ?)";
  const matchingSnapshot = "EXISTS (SELECT 1 FROM nonces WHERE nonce = ? AND snapshot = ?)";
  const insertInitial = env.DB.prepare(
    `INSERT INTO aggregates (day, channel, app_version, os_version, metric, bucket, count) SELECT ?, ?, ?, ?, ?, ?, 1 ${unseen}
     ON CONFLICT (day, channel, app_version, os_version, metric, bucket) DO UPDATE SET count = count + 1`,
  );
  const insertCrash = env.DB.prepare(
    `INSERT INTO crashes (day, channel, app_version, os_version, kind, signature, item, report) SELECT ?, ?, ?, ?, ?, ?, ?, ? ${unseen}`,
  );
  const claimNonce = env.DB.prepare("INSERT INTO nonces (nonce, day, snapshot) VALUES (?, ?, ?) ON CONFLICT DO NOTHING");
  const addDelta = env.DB.prepare(
    `INSERT INTO aggregates (day, channel, app_version, os_version, metric, bucket, count) SELECT ?, ?, ?, ?, ?, ?, ? WHERE ${matchingSnapshot}
     ON CONFLICT (day, channel, app_version, os_version, metric, bucket) DO UPDATE SET count = count + excluded.count`,
  );
  const subDelta = env.DB.prepare(
    `UPDATE aggregates SET count = count + ?
     WHERE day = ? AND channel = ? AND app_version = ? AND os_version = ? AND metric = ? AND bucket = ? AND ${matchingSnapshot}`,
  );
  const cleanZeroed = env.DB.prepare("DELETE FROM aggregates WHERE day = ? AND count <= 0");
  const updateSnapshot = env.DB.prepare("UPDATE nonces SET snapshot = ? WHERE nonce = ? AND snapshot = ?");

  const statements: D1PreparedStatement[] = [];
  for (const r of reports) {
    const nonce = r.nonce.toLowerCase();
    const os = `${r.platform} ${r.osVersion}`;
    const rows = metrics(r);
    const existing = knownNonces.get(nonce);

    if (!r.usage) {
      if (existing) continue;
      const id = crypto.randomUUID();
      for (const [metric, bucket] of rows) statements.push(insertInitial.bind(today, r.channel, r.appVersion, os, metric, bucket, nonce));
      for (const d of r.diagnostics) {
        const osVersion = d.osVersion ? `${r.platform} ${d.osVersion}` : os;
        statements.push(insertCrash.bind(today, r.channel, d.appVersion ?? r.appVersion, osVersion, d.kind, signature(d), JSON.stringify(d), id, nonce));
      }
      statements.push(claimNonce.bind(nonce, today, null));
      knownNonces.set(nonce, { day: today, snapshot: null });
      continue;
    }

    const next: NonceSnapshot = { channel: r.channel, appVersion: r.appVersion, os, rows };
    const nextJson = JSON.stringify(next);

    if (!existing) {
      const id = crypto.randomUUID();
      for (const [metric, bucket] of rows) statements.push(insertInitial.bind(today, r.channel, r.appVersion, os, metric, bucket, nonce));
      for (const d of r.diagnostics) {
        const osVersion = d.osVersion ? `${r.platform} ${d.osVersion}` : os;
        statements.push(insertCrash.bind(today, r.channel, d.appVersion ?? r.appVersion, osVersion, d.kind, signature(d), JSON.stringify(d), id, nonce));
      }
      statements.push(claimNonce.bind(nonce, today, nextJson));
      knownNonces.set(nonce, { day: today, snapshot: nextJson });
      continue;
    }

    if (existing.snapshot === null || existing.snapshot === nextJson) continue;

    let prev: NonceSnapshot;
    try {
      prev = JSON.parse(existing.snapshot) as NonceSnapshot;
    } catch {
      continue;
    }
    const changes = diffSnapshots(prev, next);
    if (changes.length === 0) continue;

    let decremented = false;
    for (const c of changes) {
      if (c.delta > 0) {
        statements.push(addDelta.bind(existing.day, c.channel, c.appVersion, c.os, c.metric, c.bucket, c.delta, nonce, existing.snapshot));
      } else {
        decremented = true;
        statements.push(subDelta.bind(c.delta, existing.day, c.channel, c.appVersion, c.os, c.metric, c.bucket, nonce, existing.snapshot));
      }
    }
    if (decremented) statements.push(cleanZeroed.bind(existing.day));
    statements.push(updateSnapshot.bind(nextJson, nonce, existing.snapshot));
    knownNonces.set(nonce, { day: existing.day, snapshot: nextJson });
  }
  if (statements.length > 0) await env.DB.batch(statements);
  return json({ accepted: reports.length });
}

async function authorized(request: Request, env: Env): Promise<boolean> {
  const given = new TextEncoder().encode(request.headers.get("authorization") ?? "");
  const expected = new TextEncoder().encode(`Bearer ${env.READ_SECRET ?? ""}`);
  if (!env.READ_SECRET || given.byteLength !== expected.byteLength) return false;
  return crypto.subtle.timingSafeEqual(given, expected);
}

/** Aggregates over a range of days, with rare versions folded into "other" and small cells left out. */
async function aggregates(url: URL, env: Env): Promise<Response> {
  const from = url.searchParams.get("from") ?? daysAgo(30);
  const to = url.searchParams.get("to") ?? utcDay();
  if (![from, to].every((d) => /^\d{4}-\d{2}-\d{2}$/.test(d))) return json({ error: "from and to are YYYY-MM-DD" }, 400);
  const min = parseMinimumCount(url, minimumCount);
  if (min === null) return json({ error: "min is an integer >= 1" }, 400);
  const { results } = await env.DB.prepare(
    `WITH apps AS (SELECT app_version FROM aggregates WHERE metric = 'reports' AND day BETWEEN ?1 AND ?2 GROUP BY app_version HAVING SUM(count) >= ?3),
          systems AS (SELECT os_version FROM aggregates WHERE metric = 'reports' AND day BETWEEN ?1 AND ?2 GROUP BY os_version HAVING SUM(count) >= ?3)
     SELECT day, channel,
            CASE WHEN app_version IN (SELECT app_version FROM apps) THEN app_version ELSE 'other' END AS appVersion,
            CASE WHEN os_version IN (SELECT os_version FROM systems) THEN os_version ELSE 'other' END AS osVersion,
            metric, bucket, SUM(count) AS count
     FROM aggregates WHERE day BETWEEN ?1 AND ?2
     GROUP BY 1, 2, 3, 4, 5, 6 HAVING SUM(count) >= ?3
     ORDER BY day, channel, metric, bucket, appVersion, osVersion`,
  )
    .bind(from, to, min)
    .all();
  return json({ from, to, minimumCount: min, rows: results });
}

async function crashes(url: URL, env: Env): Promise<Response> {
  const from = url.searchParams.get("from") ?? daysAgo(7);
  if (!/^\d{4}-\d{2}-\d{2}$/.test(from)) return json({ error: "from is YYYY-MM-DD" }, 400);
  const { results } = await env.DB.prepare(
    "SELECT day, channel, app_version AS appVersion, os_version AS osVersion, kind, item FROM crashes WHERE day >= ? ORDER BY id LIMIT 1000",
  )
    .bind(from)
    .all<{ item: string }>();
  return json({ from, items: results.map((row) => ({ ...row, item: JSON.parse(row.item) })) });
}

export default {
  async fetch(request: Request, env: Env): Promise<Response> {
    const url = new URL(request.url);
    if (url.pathname === "/v1/reports") {
      return request.method === "POST" ? ingest(request, env) : json({ error: "POST only" }, 405);
    }
    // Cloudflare Access guards /dashboard*; dashboard() checks its token again.
    if (url.pathname === "/dashboard" || url.pathname.startsWith("/dashboard/")) {
      return dashboard(request, url, env, dashboardMinimumCount);
    }
    if (request.method === "GET" && (url.pathname === "/v1/aggregates" || url.pathname === "/v1/crashes")) {
      if (!(await authorized(request, env))) return json({ error: "unauthorized" }, 401);
      return url.pathname === "/v1/aggregates" ? aggregates(url, env) : crashes(url, env);
    }
    return json({ error: "not found" }, 404);
  },

  async scheduled(_controller: ScheduledController, env: Env): Promise<void> {
    await env.DB.batch([
      env.DB.prepare("DELETE FROM crashes WHERE day < ?").bind(daysAgo(crashRetentionDays)),
      // A nonce only has to outlive the client's retries and same-day updates.
      env.DB.prepare("DELETE FROM nonces WHERE day < ?").bind(daysAgo(3)),
    ]);
  },
} satisfies ExportedHandler<Env>;
