// The dashboard's figures, worked out here so the page and
// `make telemetry-report` show the same numbers. Every query keeps only the
// per-day cells that reach the minimum count before anything is summed (see
// dashboard.ts), and every figure is built from those sums.

/** The channels a view shows unless asked otherwise: what people install. */
export const releaseChannels = ["appStore", "testFlight", "direct"];
export const transports = ["direct", "proxyJump", "cloudflareAccess", "uuRemote"];
const performanceMetrics = ["launchTime", "hangTime", "peakMemory", "cpuTime", "diskWrites"];
/** Shown by value, or (`map`) one row per key, counting the days a key was set. */
const environmentMetrics: [string, "value" | "map"][] = [
  ["language", "value"],
  ["regionGroup", "value"],
  ["level", "value"],
  ["usage.keyTypes", "map"],
  ["usage.authMethodUsed", "map"],
  ["usage.redactionMode", "value"],
  ["usage.identities", "value"],
  ["usage.savedHosts", "value"],
  ["usage.activeDaysLast28", "value"],
  ["detail.remoteOSFamily", "map"],
];

export interface SummaryRequest {
  from: string;
  to: string;
  minimumCount: number;
  channels: string[];
  /** One app version, or "" for all. */
  version: string;
}

export interface Share {
  name: string;
  count: number;
}

/** A calendar week (Monday to Sunday) or month, in UTC days. */
export interface Period {
  start: string;
  end: string;
  /** Devices whose first engaged day of the period fell in it. */
  count: number;
  /** Daily reports in the period, and how many carry the first-day flags (schema 2). */
  deviceDays: number;
  flaggedDeviceDays: number;
}

export interface Summary {
  from: string;
  to: string;
  minimumCount: number;
  channels: string[];
  version: string;
  options: { channels: Share[]; versions: Share[] };
  /** Daily reports in the view, and how many of them have schema 2's fields. */
  deviceDays: number;
  schema2DeviceDays: number;
  audience: {
    daily: { day: string; opened: number; engaged: number }[];
    /** Days in the view that have ended; averages leave today out. */
    fullDays: number;
    openedPerDay: number | null;
    engagedPerDay: number | null;
    weeks: Period[];
    months: Period[];
    newDevices: number;
    breakdowns: Record<"platform" | "appVersion" | "osVersion" | "deviceClass" | "channel", Share[]>;
  };
  stability: {
    versions: { version: string; deviceDays: number; crashes: number; hangs: number }[];
    /**
     * Items alike: by the function their first app frame is in once
     * `make telemetry-crashes` has named it, by their signature before.
     * `signature` is then the one with the most reports.
     */
    signatures: { kind: string; symbol: string | null; signature: string; versions: string[]; reports: number; lastDay: string }[];
  };
  connections: {
    attempted: number;
    failed: number;
    transports: { transport: string; attempted: number; failed: number; outcomes: Share[] }[];
  };
  features: {
    engagedDeviceDays: number;
    /** Engaged device-days by how many features they used, "5" for five or more. */
    perDay: Share[];
    /** The first day the Worker counted it on, whatever the filters; reports of earlier days have none. */
    perDaySince: string | null;
    weeks: string[];
    rows: { name: string; deviceDays: number; buckets: Share[]; weekly: (number | null)[] }[];
  };
  setup: {
    iCloudSync: number;
    customTheme: number;
    hostsByTransport: Share[];
    menuBarServers: Share[];
  };
  performance: { name: string; buckets: Share[] }[];
  environment: { name: string; rows: Share[] }[];
}

export type Row = Record<string, unknown>;
/** Runs statements in one batch and returns each one's rows. */
export type Run = (statements: { sql: string; params: (string | number)[] }[]) => Promise<Row[][]>;

const dayMs = 86_400_000;
const utcDay = (time: number) => new Date(time).toISOString().slice(0, 10);
const timeOf = (day: string) => Date.parse(`${day}T00:00:00Z`);
const addDays = (day: string, n: number) => utcDay(timeOf(day) + n * dayMs);
const mondayOf = (day: string) => addDays(day, -((new Date(timeOf(day)).getUTCDay() + 6) % 7));
const monthOf = (day: string) => `${day.slice(0, 7)}-01`;
const addMonths = (day: string, n: number) => {
  const date = new Date(timeOf(monthOf(day)));
  date.setUTCMonth(date.getUTCMonth() + n);
  return utcDay(date.getTime());
};
const earliest = (...days: string[]) => days.reduce((a, b) => (a < b ? a : b));
const latest = (...days: string[]) => days.reduce((a, b) => (a > b ? a : b));

/** Newest first, numerically; anything that is not a version ("other") last. */
export const byVersionDescending = (a: string, b: string) => {
  const parts = (v: string) => (/^\d+(\.\d+)*$/.test(v) ? v.split(".").map(Number) : null);
  const [x, y] = [parts(a), parts(b)];
  if (!x || !y) return x ? -1 : y ? 1 : a.localeCompare(b);
  for (let i = 0; i < Math.max(x.length, y.length); i++) {
    if ((x[i] ?? 0) !== (y[i] ?? 0)) return (y[i] ?? 0) - (x[i] ?? 0);
  }
  return 0;
};

/** Sums of counts by metric and bucket. */
class Totals {
  private readonly cells = new Map<string, Map<string, number>>();

  add(metric: string, bucket: string, count: number) {
    let buckets = this.cells.get(metric);
    if (!buckets) this.cells.set(metric, (buckets = new Map()));
    buckets.set(bucket, (buckets.get(bucket) ?? 0) + count);
  }

  get(metric: string, bucket: string) {
    return this.cells.get(metric)?.get(bucket) ?? 0;
  }

  /** Every bucket's count: for a count metric, the days it was used at all. */
  total(metric: string) {
    let sum = 0;
    for (const count of this.cells.get(metric)?.values() ?? []) sum += count;
    return sum;
  }

  /** Largest first, unless `order` lists the buckets in their own order. */
  shares(metric: string, order?: string[]): Share[] {
    const shares = [...(this.cells.get(metric) ?? [])].map(([name, count]) => ({ name, count }));
    if (!order) return shares.sort((a, b) => b.count - a.count || a.name.localeCompare(b.name));
    return shares.sort((a, b) => order.indexOf(a.name) - order.indexOf(b.name));
  }

  /** The last key of each metric under `prefix`, with its total. */
  children(prefix: string): Share[] {
    return [...this.cells.keys()]
      .filter((metric) => metric.startsWith(`${prefix}.`) && !metric.slice(prefix.length + 1).includes("."))
      .map((metric) => ({ name: metric.slice(prefix.length + 1), count: this.total(metric) }))
      .sort((a, b) => b.count - a.count || a.name.localeCompare(b.name));
  }

  merge(metric: string, into: Totals, as = metric) {
    for (const [bucket, count] of this.cells.get(metric) ?? []) into.add(as, bucket, count);
  }
}

const numeric = (shares: Share[]) => shares.sort((a, b) => Number(a.name) - Number(b.name));

export async function summarize(run: Run, q: SummaryRequest, today = utcDay(Date.now())): Promise<Summary> {
  const channels = JSON.stringify(q.channels);
  const minimum = "CAST(?3 AS INTEGER)";
  const filtered = `channel IN (SELECT value FROM json_each(?4)) AND (?5 = '' OR app_version = ?5)`;
  const view = [q.from, q.to, q.minimumCount, channels, q.version];
  // The tiles compare the last two whole weeks and months, which may start before the range.
  const flagsFrom = earliest(q.from, addMonths(q.to, -2), addDays(mondayOf(q.to), -14));
  const dimension = (name: string, column: string) =>
    `SELECT day, '${name}' AS metric, ${column} AS bucket, SUM(count) AS count FROM base WHERE metric = 'reports' AND bucket = 'usage' GROUP BY 1, 3`;
  const crashItems = `SELECT day, app_version, kind, signature, symbol, COALESCE(NULLIF(report, ''), 'row ' || id) AS report
                      FROM crashes WHERE day BETWEEN ?1 AND ?2 AND ${filtered}`;

  const [cellRows, optionRows, flagRows, versionCrashRows, signatureRows, featuresSinceRows] = await run([
    {
      // Each day's cells; app version, OS version and platform of daily
      // reports ride along as metrics, with values under the minimum on a
      // day folded into "other" that day.
      sql: `WITH base AS (SELECT * FROM aggregates WHERE day BETWEEN ?1 AND ?2 AND ${filtered}),
                 dimensions AS (${dimension("dim.appVersion", "app_version")}
                                UNION ALL ${dimension("dim.osVersion", "os_version")}
                                UNION ALL ${dimension("dim.platform", "substr(os_version, 1, instr(os_version, ' ') - 1)")}
                                UNION ALL ${dimension("dim.channel", "channel")}),
                 folded AS (SELECT day, metric, CASE WHEN count >= ${minimum} THEN bucket ELSE 'other' END AS bucket, SUM(count) AS count
                            FROM dimensions GROUP BY 1, 2, 3)
            SELECT day, metric, bucket, SUM(count) AS count FROM base GROUP BY 1, 2, 3 HAVING SUM(count) >= ${minimum}
            UNION ALL
            SELECT day, metric, bucket, count FROM folded WHERE count >= ${minimum}`,
      params: view,
    },
    {
      // What the filters can choose from: the channels with their device-days,
      // and every version any report came from.
      sql: `WITH daily AS (SELECT channel, SUM(count) AS count FROM aggregates
                           WHERE metric = 'reports' AND bucket = 'usage' AND day BETWEEN ?1 AND ?2
                           GROUP BY day, channel, app_version HAVING SUM(count) >= ${minimum}),
                 every AS (SELECT app_version, SUM(count) AS count FROM aggregates
                           WHERE metric = 'reports' AND day BETWEEN ?1 AND ?2
                           GROUP BY day, channel, app_version HAVING SUM(count) >= ${minimum})
            SELECT 'channel' AS kind, channel AS name, SUM(count) AS count FROM daily GROUP BY channel
            UNION ALL
            SELECT 'version' AS kind, app_version AS name, SUM(count) AS count FROM every GROUP BY app_version`,
      params: [q.from, q.to, q.minimumCount],
    },
    {
      sql: `SELECT day, metric, SUM(count) AS count FROM aggregates
            WHERE day BETWEEN ?1 AND ?2 AND ${filtered}
              AND ((metric IN ('usage.firstDayOfWeek', 'usage.firstDayOfMonth') AND bucket = 'true')
                   OR (metric = 'schema' AND bucket = '2') OR (metric = 'reports' AND bucket = 'usage'))
            GROUP BY 1, 2 HAVING SUM(count) >= ${minimum}`,
      params: [flagsFrom, q.to, q.minimumCount, channels, q.version],
    },
    {
      // A crash cell counts distinct reports, not items: one device
      // crash-looping within a report fills no cell on its own. An item
      // without a report id (stored by a Worker older than migration 0003)
      // counts as a report of its own.
      sql: `WITH items AS (${crashItems}),
                 cells AS (SELECT day, app_version, kind, COUNT(DISTINCT report) AS count FROM items
                           GROUP BY 1, 2, 3 HAVING COUNT(DISTINCT report) >= ${minimum})
            SELECT app_version AS version, kind, SUM(count) AS count FROM cells GROUP BY 1, 2`,
      params: view,
    },
    {
      sql: `WITH items AS (${crashItems}),
                 versions AS (SELECT day, app_version FROM items GROUP BY 1, 2 HAVING COUNT(DISTINCT report) >= ${minimum}),
                 cells AS (SELECT c.day, c.kind, c.signature, CASE WHEN v.day IS NULL THEN 'other' ELSE c.app_version END AS version,
                                  COUNT(DISTINCT c.report) AS count, MAX(c.symbol) AS symbol
                           FROM items c LEFT JOIN versions v ON v.day = c.day AND v.app_version = c.app_version
                           GROUP BY 1, 2, 3, 4 HAVING COUNT(DISTINCT c.report) >= ${minimum})
            SELECT kind, signature, MAX(symbol) AS symbol, version, SUM(count) AS count, MAX(day) AS lastDay FROM cells GROUP BY 1, 2, 4`,
      params: view,
    },
    {
      // Over every channel and version, so a narrow view does not move the
      // day; still only a day whose count reaches the minimum.
      sql: `SELECT MIN(day) AS day FROM (SELECT day FROM aggregates WHERE metric = 'derived.featuresUsed'
                                         GROUP BY day HAVING SUM(count) >= CAST(?1 AS INTEGER))`,
      params: [q.minimumCount],
    },
  ]);

  const days: string[] = [];
  for (let day = q.from; day <= q.to && day <= today; day = addDays(day, 1)) days.push(day);

  const range = new Totals();
  const byDay = new Map<string, Totals>();
  const byWeek = new Map<string, Totals>();
  for (const { day, metric, bucket, count } of cellRows as { day: string; metric: string; bucket: string; count: number }[]) {
    range.add(metric, bucket, count);
    for (const [map, key] of [
      [byDay, day],
      [byWeek, mondayOf(day)],
    ] as const) {
      if (!map.has(key)) map.set(key, new Totals());
      map.get(key)!.add(metric, bucket, count);
    }
  }

  const deviceDays = range.get("reports", "usage");
  const engagedDeviceDays = range.get("derived.engaged", "true");
  const daily = days.map((day) => ({
    day,
    opened: byDay.get(day)?.get("reports", "usage") ?? 0,
    engaged: byDay.get(day)?.get("derived.engaged", "true") ?? 0,
  }));
  const ended = daily.filter((d) => d.day < today);
  const perDay = (key: "opened" | "engaged") => (ended.length ? ended.reduce((sum, d) => sum + d[key], 0) / ended.length : null);

  // Weeks and months that have ended, each counted by the first-day flags its days carry.
  const flags = flagRows as { day: string; metric: string; count: number }[];
  const periods = (startOf: (day: string) => string, next: (start: string) => string, metric: string) => {
    const found = new Map<string, Period>();
    for (const { day, metric: name, count } of flags) {
      const start = startOf(day);
      const last = addDays(next(start), -1);
      if (last >= today || last > q.to) continue;
      const period = found.get(start) ?? { start, end: last, count: 0, deviceDays: 0, flaggedDeviceDays: 0 };
      if (name === metric) period.count += count;
      if (name === "schema") period.flaggedDeviceDays += count;
      if (name === "reports") period.deviceDays += count;
      found.set(start, period);
    }
    return [...found.values()].sort((a, b) => a.start.localeCompare(b.start));
  };

  const options = optionRows as { kind: "channel" | "version"; name: string; count: number }[];
  const optionShares = (kind: "channel" | "version") => {
    const shares = options.filter((o) => o.kind === kind).map(({ name, count }) => ({ name, count }));
    return shares.sort(kind === "version" ? (a, b) => byVersionDescending(a.name, b.name) : (a, b) => b.count - a.count);
  };

  const crashesByVersion = new Map<string, { crashes: number; hangs: number }>();
  for (const { version, kind, count } of versionCrashRows as { version: string; kind: string; count: number }[]) {
    const entry = crashesByVersion.get(version) ?? { crashes: 0, hangs: 0 };
    if (kind === "crash") entry.crashes += count;
    if (kind === "hang") entry.hangs += count;
    crashesByVersion.set(version, entry);
  }
  const versionNames = new Set([...range.shares("dim.appVersion").map((s) => s.name), ...crashesByVersion.keys()]);
  type SignatureRow = { kind: string; signature: string; symbol: string | null; version: string; count: number; lastDay: string };
  type SignatureGroup = Summary["stability"]["signatures"][number] & { bySignature: Map<string, number> };
  const signatures = new Map<string, SignatureGroup>();
  for (const row of signatureRows as SignatureRow[]) {
    const key = `${row.kind}\0${row.symbol === null ? `signature\0${row.signature}` : `symbol\0${row.symbol}`}`;
    const entry: SignatureGroup = signatures.get(key) ?? { kind: row.kind, symbol: row.symbol, signature: row.signature, versions: [], reports: 0, lastDay: row.lastDay, bySignature: new Map() };
    if (!entry.versions.includes(row.version)) entry.versions.push(row.version);
    entry.reports += row.count;
    entry.lastDay = latest(entry.lastDay, row.lastDay);
    entry.bySignature.set(row.signature, (entry.bySignature.get(row.signature) ?? 0) + row.count);
    signatures.set(key, entry);
  }

  const outcomesOf = (transport: string) =>
    range
      .children(`usage.connections.${transport}`)
      .filter((s) => s.name !== "success" && s.count > 0);

  const weeks = [...new Set(days.map(mondayOf))];
  const featureMetrics = [
    ...range.children("usage.counts").map((s) => `usage.counts.${s.name}`),
    ...range.children("usage.portForwardsStarted").map((s) => `usage.portForwardsStarted.${s.name}`),
  ];

  const performance = performanceMetrics.map((name) => {
    const merged = new Totals();
    range.merge(`usage.metrics.${name}`, merged, name);
    range.merge(`detail.metrics.${name}`, merged, name);
    return { name, buckets: numeric(merged.shares(name)) };
  });
  const latency = new Totals();
  for (const source of ["usage.connectLatency", "detail.connectLatency"]) {
    for (const { name, count } of range.children(source)) latency.add("connectLatency", name, count);
  }
  performance.push({
    name: "connectLatency",
    buckets: latency.shares("connectLatency", ["under100ms", "under300ms", "under1s", "under3s", "over3s"]),
  });

  return {
    from: q.from,
    to: q.to,
    minimumCount: q.minimumCount,
    channels: q.channels,
    version: q.version,
    options: { channels: optionShares("channel"), versions: optionShares("version") },
    deviceDays,
    schema2DeviceDays: range.get("schema", "2"),
    audience: {
      daily,
      fullDays: ended.length,
      openedPerDay: perDay("opened"),
      engagedPerDay: perDay("engaged"),
      weeks: periods(mondayOf, (start) => addDays(start, 7), "usage.firstDayOfWeek"),
      months: periods(monthOf, (start) => addMonths(start, 1), "usage.firstDayOfMonth"),
      newDevices: range.get("usage.firstDayEver", "true"),
      breakdowns: {
        platform: range.shares("dim.platform"),
        appVersion: range.shares("dim.appVersion").sort((a, b) => byVersionDescending(a.name, b.name)),
        osVersion: range.shares("dim.osVersion"),
        deviceClass: range.shares("deviceClass"),
        channel: range.shares("dim.channel"),
      },
    },
    stability: {
      versions: [...versionNames].sort(byVersionDescending).map((version) => ({
        version,
        deviceDays: range.get("dim.appVersion", version),
        crashes: crashesByVersion.get(version)?.crashes ?? 0,
        hangs: crashesByVersion.get(version)?.hangs ?? 0,
      })),
      signatures: [...signatures.values()]
        .map(({ bySignature, ...s }) => ({
          ...s,
          signature: [...bySignature].sort((a, b) => b[1] - a[1] || a[0].localeCompare(b[0]))[0][0],
          versions: s.versions.sort(byVersionDescending),
        }))
        .sort((a, b) => b.reports - a.reports || b.lastDay.localeCompare(a.lastDay)),
    },
    connections: {
      attempted: range.get("derived.connectAttempted", "any"),
      failed: range.get("derived.connectFailed", "any"),
      transports: transports
        .map((transport) => ({
          transport,
          attempted: range.get("derived.connectAttempted", transport),
          failed: range.get("derived.connectFailed", transport),
          outcomes: outcomesOf(transport),
        }))
        .filter((t) => t.attempted > 0),
    },
    features: {
      engagedDeviceDays,
      perDay: numeric(range.shares("derived.featuresUsed")),
      perDaySince: (featuresSinceRows[0]?.day as string | null | undefined) ?? null,
      weeks,
      rows: featureMetrics
        .map((metric) => ({
          name: metric.slice("usage.".length),
          deviceDays: range.total(metric),
          buckets: numeric(range.shares(metric)),
          weekly: weeks.map((week) => {
            const totals = byWeek.get(week);
            const engaged = totals?.get("derived.engaged", "true") ?? 0;
            return engaged ? (totals?.total(metric) ?? 0) / engaged : null;
          }),
        }))
        .sort((a, b) => b.deviceDays - a.deviceDays || a.name.localeCompare(b.name)),
    },
    setup: {
      iCloudSync: range.get("usage.iCloudSyncEnabled", "true"),
      customTheme: range.get("usage.customTheme", "true"),
      hostsByTransport: transports
        .map((transport) => ({ name: transport, count: range.total(`usage.savedHosts.${transport}`) }))
        .filter((s) => s.count > 0),
      menuBarServers: numeric(range.shares("usage.menuBarServers")),
    },
    performance,
    environment: environmentMetrics.map(([name, kind]) => {
      const rows = kind === "map" ? range.children(name) : range.shares(name);
      return { name, rows: rows.every((r) => /^\d+$/.test(r.name)) ? numeric(rows) : rows };
    }),
  };
}
