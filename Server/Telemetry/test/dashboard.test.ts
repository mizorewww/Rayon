import { env } from "cloudflare:test";
import { exportJWK, generateKeyPair, SignJWT, type CryptoKey } from "jose";
import { beforeAll, beforeEach, describe, expect, it, vi } from "vitest";
import worker from "../src/index";
import type { Summary } from "../src/summary";
import samples from "../../../Foundation/Telemetry/Tests/TelemetryTests/Fixtures/report-sample.json";

const team = "https://rayon-test.cloudflareaccess.com";
let accessKey: CryptoKey;
let strangerKey: CryptoKey;

beforeAll(async () => {
  const pair = await generateKeyPair("RS256", { extractable: true });
  strangerKey = (await generateKeyPair("RS256")).privateKey;
  accessKey = pair.privateKey;
  const jwk = { ...(await exportJWK(pair.publicKey)), kid: "access", alg: "RS256", use: "sig" };
  const realFetch = globalThis.fetch;
  vi.spyOn(globalThis, "fetch").mockImplementation(async (input, init) =>
    String(input instanceof Request ? input.url : input) === `${team}/cdn-cgi/access/certs` ? Response.json({ keys: [jwk] }) : realFetch(input, init),
  );
});

beforeEach(async () => {
  await env.DB.batch(["aggregates", "crashes", "nonces"].map((t) => env.DB.prepare(`DELETE FROM ${t}`)));
});

const token = (claims: { aud?: string; iss?: string; exp?: number | null; iat?: false; key?: CryptoKey } = {}) => {
  const jwt = new SignJWT({ email: "admin@example.com" })
    .setProtectedHeader({ alg: "RS256", kid: "access" })
    .setIssuer(claims.iss ?? team)
    .setAudience(claims.aud ?? "test-aud");
  if (claims.iat !== false) jwt.setIssuedAt();
  if (claims.exp !== null) jwt.setExpirationTime(claims.exp ?? "1h");
  return jwt.sign(claims.key ?? accessKey);
};

const get = (path: string, jwt?: string) =>
  worker.fetch(new Request(`https://telemetry.test${path}`, { headers: jwt ? { "cf-access-jwt-assertion": jwt } : {} }), env);

const post = (reports: unknown[]) =>
  worker.fetch(new Request("https://telemetry.test/v1/reports", { method: "POST", body: JSON.stringify({ reports }) }), env);
const withNonce = <T extends object>(sample: T, n: number) => ({ ...structuredClone(sample), nonce: `00000000-0000-4000-8000-${String(n).padStart(12, "0")}` });
const today = () => new Date().toISOString().slice(0, 10);

const summary = async (query: string, jwt: string) => {
  const response = await get(`/dashboard/api/summary${query}`, jwt);
  expect(response.status).toBe(200);
  return (await response.json()) as Summary & { viewer: string };
};

/** Cells written straight to D1, for figures the app's sample reports do not reach. */
const insert = (cells: [day: string, metric: string, bucket: string, count: number][], version = "5.2.0") =>
  env.DB.batch(
    cells.map(([day, metric, bucket, count]) =>
      env.DB.prepare("INSERT INTO aggregates VALUES (?, 'appStore', ?, 'macOS 15.4', ?, ?, ?)").bind(day, version, metric, bucket, count),
    ),
  );

/** Every count in a summary, keyed by its path; averages and ratios are left out. */
const leaves = (value: unknown, path = "", out = new Map<string, number>()) => {
  if (/(PerDay|fullDays|minimumCount|weekly)$/.test(path)) return out;
  if (Array.isArray(value)) {
    for (const item of value) {
      const key = typeof item === "object" && item ? ["day", "name", "version", "transport", "signature", "start"].map((k) => (item as Record<string, unknown>)[k]).find((v) => v !== undefined) : item;
      leaves(item, `${path}[${String(key)}]`, out);
    }
  } else if (typeof value === "object" && value !== null) {
    for (const [key, inner] of Object.entries(value)) leaves(inner, `${path}.${key}`, out);
  } else if (typeof value === "number") {
    out.set(path, value);
  }
  return out;
};

describe("dashboard", () => {
  it.each<[string, () => Promise<string | undefined>]>([
    ["no token", async () => undefined],
    ["a token signed by another key", () => token({ key: strangerKey })],
    ["a token for another application", () => token({ aud: "other-app" })],
    ["a token from another team", () => token({ iss: "https://elsewhere.cloudflareaccess.com" })],
    ["an expired token", () => token({ exp: Math.floor(Date.now() / 1000) - 600 })],
    ["a token without an expiry", () => token({ exp: null })],
    ["a token without an issue time", () => token({ iat: false })],
    ["a token that is not a JWT", async () => "not-a-jwt"],
  ])("refuses %s with a bare 403", async (_, make) => {
    for (const path of ["/dashboard", "/dashboard/api/summary", "/dashboard/anything"]) {
      const response = await get(path, await make());
      expect(response.status).toBe(403);
      expect(await response.text()).toBe("");
    }
  });

  it("does not take the token from a cookie or the query", async () => {
    const jwt = await token();
    const cookie = await worker.fetch(new Request("https://telemetry.test/dashboard", { headers: { cookie: `CF_Authorization=${jwt}` } }), env);
    expect(cookie.status).toBe(403);
    expect((await get(`/dashboard?token=${jwt}`)).status).toBe(403);
  });

  it("serves the page under a strict content security policy", async () => {
    const response = await get("/dashboard", await token());
    expect(response.status).toBe(200);
    const csp = response.headers.get("content-security-policy") ?? "";
    const nonce = /'nonce-([^']+)'/.exec(csp)?.[1];
    expect(nonce).toBeTruthy();
    expect(csp).toContain("default-src 'none'");
    const html = await response.text();
    expect(html).toContain(`<script nonce="${nonce}">`);
    expect(html).not.toContain("{{nonce}}");
  });

  it("shows single-report cells by default (minimumCount = 1)", async () => {
    const single = withNonce(samples[0], 1);
    single.appVersion = "3.0.0";
    await post([single]);

    const data = await summary("", await token());
    expect(data.viewer).toBe("admin@example.com");
    expect(data.minimumCount).toBe(1);
    expect(data.deviceDays).toBe(1);
    expect(data.audience.daily.at(-1)).toEqual({ day: today(), opened: 1, engaged: 1 });
    expect(data.audience.breakdowns.appVersion).toEqual([{ name: "3.0.0", count: 1 }]);
    expect(data.features.rows).toContainEqual(expect.objectContaining({ name: "counts.terminalSessionsOpened", deviceDays: 1, buckets: [{ name: "6", count: 1 }] }));
    // The sample's crash happened in 5.2.0, before the device moved to 3.0.0.
    expect(data.stability.signatures).toEqual([expect.objectContaining({ kind: "crash", versions: ["5.2.0"], reports: 1 })]);
    expect(data.stability.versions).toEqual([
      { version: "5.2.0", deviceDays: 0, crashes: 1, hangs: 0 },
      { version: "3.0.0", deviceDays: 1, crashes: 0, hangs: 0 },
    ]);
    expect(JSON.stringify(data)).not.toContain("callStacks");
  });

  it("works out engaged devices, crash rates and the filters", async () => {
    const open = withNonce(samples[0], 10);
    open.diagnostics = [];
    for (const counts of [open.usage!.counts, open.usage!.portForwardsStarted] as Record<string, number>[]) {
      for (const key of Object.keys(counts)) counts[key] = 0;
    }
    const used = Array.from({ length: 3 }, (_, i) => ({ ...withNonce(samples[0], 20 + i), diagnostics: [] }));
    const testFlight = { ...withNonce(samples[0], 30), channel: "testFlight", appVersion: "5.3.0" };
    const crashed = withNonce(samples[1], 40);
    await post([open, ...used, testFlight, crashed]);

    const data = await summary("", await token());
    expect(data.channels).toEqual(["appStore", "testFlight", "direct"]);
    expect(data.deviceDays).toBe(5);
    expect(data.audience.daily.at(-1)).toEqual({ day: today(), opened: 5, engaged: 4 });
    // Device-days: the crash report is not one.
    expect(data.options.channels).toEqual([
      { name: "appStore", count: 4 },
      { name: "testFlight", count: 1 },
    ]);
    expect(data.options.versions.map((v) => v.name)).toEqual(["5.3.0", "5.2.0"]);
    // The TestFlight report's crash item names the version that crashed, 5.2.0, as the crash report's does.
    expect(data.stability.versions).toEqual([
      { version: "5.3.0", deviceDays: 1, crashes: 0, hangs: 0 },
      { version: "5.2.0", deviceDays: 4, crashes: 2, hangs: 0 },
    ]);
    expect(data.features.engagedDeviceDays).toBe(4);

    const appStore = await summary("?channels=appStore&version=5.2.0", await token());
    expect(appStore.deviceDays).toBe(4);
    expect(appStore.audience.breakdowns.channel).toEqual([{ name: "appStore", count: 4 }]);
    expect(appStore.stability.versions).toEqual([{ version: "5.2.0", deviceDays: 4, crashes: 1, hangs: 0 }]);
  });

  it("counts weekly and monthly actives from the first-day flags of weeks and months that ended", async () => {
    // Mondays to Sundays; 2026-11-01 is a Sunday, 2026-11-30 a Monday.
    await insert([
      ["2026-11-02", "reports", "usage", 6],
      ["2026-11-02", "usage.firstDayOfWeek", "true", 3],
      ["2026-11-02", "usage.firstDayOfMonth", "true", 2],
      ["2026-11-02", "schema", "2", 4],
      ["2026-11-08", "usage.firstDayOfWeek", "true", 1],
      ["2026-11-08", "schema", "2", 2],
      ["2026-11-10", "usage.firstDayOfWeek", "true", 2],
      ["2026-11-10", "usage.firstDayOfMonth", "true", 1],
      ["2026-11-10", "schema", "2", 2],
      ["2026-11-30", "usage.firstDayOfWeek", "true", 5],
      ["2026-11-30", "schema", "2", 5],
    ]);
    const data = await summary("?from=2026-11-01&to=2026-12-01", await token());
    // Two of the first day's six daily reports came from an app without the flags.
    expect(data.audience.weeks).toEqual([
      { start: "2026-11-02", end: "2026-11-08", count: 4, deviceDays: 6, flaggedDeviceDays: 6 },
      { start: "2026-11-09", end: "2026-11-15", count: 2, deviceDays: 0, flaggedDeviceDays: 2 },
    ]);
    expect(data.audience.months).toEqual([{ start: "2026-11-01", end: "2026-11-30", count: 3, deviceDays: 6, flaggedDeviceDays: 13 }]);
  });

  it("reads connection failures by transport", async () => {
    await insert([
      ["2026-11-20", "reports", "usage", 10],
      ["2026-11-20", "schema", "2", 10],
      ["2026-11-20", "derived.connectAttempted", "any", 8],
      ["2026-11-20", "derived.connectAttempted", "direct", 7],
      ["2026-11-20", "derived.connectAttempted", "uuRemote", 2],
      ["2026-11-20", "derived.connectFailed", "any", 3],
      ["2026-11-20", "derived.connectFailed", "direct", 2],
      ["2026-11-20", "derived.connectFailed", "uuRemote", 1],
      ["2026-11-20", "usage.connections.direct.success", "6", 7],
      ["2026-11-20", "usage.connections.direct.timeout", "1", 2],
      ["2026-11-20", "usage.connections.uuRemote.tunnelFailed", "2", 1],
    ]);
    const data = await summary("?from=2026-11-20&to=2026-11-20", await token());
    expect(data.schema2DeviceDays).toBe(10);
    expect(data.connections).toEqual({
      attempted: 8,
      failed: 3,
      transports: [
        { transport: "direct", attempted: 7, failed: 2, outcomes: [{ name: "timeout", count: 2 }] },
        { transport: "uuRemote", attempted: 2, failed: 1, outcomes: [{ name: "tunnelFailed", count: 1 }] },
      ],
    });
  });

  it("dates features per day from the first day the Worker counted them, whatever the view", async () => {
    await insert([["2026-11-20", "derived.featuresUsed", "2", 3]], "5.1.0");
    await insert([
      ["2026-11-22", "derived.featuresUsed", "3", 4],
      ["2026-11-23", "derived.featuresUsed", "1", 12],
    ]);
    // Another version's reports had it first.
    expect((await summary("?from=2026-11-01&to=2026-11-30&version=5.2.0", await token())).features.perDaySince).toBe("2026-11-20");
    // Under ?min=10 only a day that reaches it counts.
    expect((await summary("?from=2026-11-01&to=2026-11-30&min=10", await token())).features.perDaySince).toBe("2026-11-23");
  });

  it("sums the range and leaves out every cell under ?min=10", async () => {
    // Thirteen diagnostics reports, three of them from a build that stays under the minimum, and four usage reports.
    const reports = Array.from({ length: 13 }, (_, i) => withNonce(samples[1], i));
    for (const r of reports.slice(10)) r.appVersion = "4.9.0";
    await post(reports.slice(0, 10));
    await post(reports.slice(10));
    await post(Array.from({ length: 4 }, (_, i) => withNonce(samples[0], 100 + i)));

    const data = await summary("?min=10", await token());
    expect(data.minimumCount).toBe(10);
    // Four daily reports stay under ten, so nothing about them shows.
    expect(data.deviceDays).toBe(0);
    expect(data.features.rows).toEqual([]);
    expect(data.environment.every((group) => group.rows.length === 0)).toBe(true);
    expect(data.options.versions).toEqual([{ name: "5.2.0", count: 14 }]);
    // A crash item counts under its own app version, which all seventeen give as 5.2.0.
    expect(data.stability.signatures).toEqual([
      { kind: "crash", symbol: null, signature: "crash NSInvalidArgumentException EXC 1 SIG 11 70B89F27+0x285b8", versions: ["5.2.0"], reports: 17, lastDay: today() },
    ]);
    expect(data.stability.versions).toEqual([{ version: "5.2.0", deviceDays: 0, crashes: 17, hangs: 0 }]);
    expect(JSON.stringify(data)).not.toContain("callStacks");
  });

  it("reveals nothing under ?min=10 by differencing two ranges", async () => {
    // Five days of twenty reports, plus a rare build with a rare language
    // (two reports a day, three on the last) and a crash in two reports a day.
    // Over 11-01..05 each sums to ten or more, over 11-01..04 it does not, so
    // a range-wide threshold would reveal the last day's small cells.
    const days = ["2026-11-01", "2026-11-02", "2026-11-03", "2026-11-04", "2026-11-05"];
    const crashes: D1PreparedStatement[] = [];
    for (const [i, day] of days.entries()) {
      const last = i === days.length - 1;
      await insert([
        [day, "reports", "usage", 20],
        [day, "derived.engaged", "true", 20],
        [day, "language", "en", 20],
      ]);
      await insert(
        [
          [day, "reports", "usage", last ? 3 : 2],
          [day, "language", "fr", last ? 3 : 2],
        ],
        "4.9.0",
      );
      for (let r = 0; r < 2; r++) {
        crashes.push(
          env.DB.prepare(
            "INSERT INTO crashes (day, channel, app_version, os_version, kind, signature, item, report) VALUES (?, 'appStore', '5.2.0', 'macOS 15.4', 'crash', 'crash SIG 11', '{}', ?)",
          ).bind(day, `${day} ${r}`),
        );
      }
    }
    await env.DB.batch(crashes);

    const jwt = await token();
    const [wide, narrow] = [await summary("?from=2026-11-01&to=2026-11-05&min=10", jwt), await summary("?from=2026-11-01&to=2026-11-04&min=10", jwt)];
    const [a, b] = [leaves(wide), leaves(narrow)];
    for (const key of new Set([...a.keys(), ...b.keys()])) {
      const difference = (a.get(key) ?? 0) - (b.get(key) ?? 0);
      expect(difference === 0 || difference >= 10, `${key}: ${difference}`).toBe(true);
    }
    expect(wide.environment.find((g) => g.name === "language")?.rows).toEqual([{ name: "en", count: 100 }]);
    expect(wide.audience.breakdowns.appVersion).toEqual([{ name: "5.2.0", count: 100 }]);
    expect(wide.stability.signatures).toEqual([]);
  });

  it("counts crash cells by report, not by item", async () => {
    // Nine reports from a crash-looping build, twenty items each.
    const looping = Array.from({ length: 9 }, (_, i) => {
      const r = withNonce(samples[1], i);
      r.diagnostics = Array.from({ length: 20 }, () => structuredClone(samples[1].diagnostics[0]));
      return r;
    });
    expect((await post(looping)).status).toBe(200);
    const jwt = await token();
    const reports = async (query = "") => (await summary(query, jwt)).stability.signatures.map((s) => s.reports);
    expect(await reports()).toEqual([9]);
    expect(await reports("?min=10")).toEqual([]);
    await post([withNonce(samples[1], 9)]);
    expect(await reports("?min=10")).toEqual([10]);
  });

  it("counts each crash item without a report id as a report of its own", async () => {
    // Items an older Worker stored while migration 0003 was already applied.
    await env.DB.batch(
      Array.from({ length: 10 }, () =>
        env.DB.prepare(
          "INSERT INTO crashes (day, channel, app_version, os_version, kind, signature, item, report) VALUES (?, 'appStore', '5.2.0', 'macOS 15.4', 'crash', 'crash SIG 11', '{}', '')",
        ).bind(today()),
      ),
    );
    const data = await summary("", await token());
    expect(data.stability.signatures).toEqual([{ kind: "crash", symbol: null, signature: "crash SIG 11", versions: ["5.2.0"], reports: 10, lastDay: today() }]);
  });

  it("groups crashes by the function they stopped in once it is named", async () => {
    const insert = (version: string, signature: string, symbol: string | null, report: string) =>
      env.DB.prepare(
        "INSERT INTO crashes (day, channel, app_version, os_version, kind, signature, symbol, item, report) VALUES (?, 'appStore', ?, 'macOS 15.4', 'crash', ?, ?, '{}', ?)",
      ).bind(today(), version, signature, symbol, report);
    await env.DB.batch([
      // One function, two builds: two signatures, one group.
      insert("5.2.0", "crash SIG 11 70B89F27+0x285b8", "RDMachine.connect()", "a"),
      insert("5.2.0", "crash SIG 11 70B89F27+0x285b8", "RDMachine.connect()", "b"),
      insert("5.3.0", "crash SIG 11 1C2D3E4F+0x2860c", "RDMachine.connect()", "c"),
      // Not named yet: its signature alone.
      insert("5.3.0", "crash SIG 6 1C2D3E4F+0x1000", null, "d"),
    ]);
    const data = await summary("", await token());
    expect(data.stability.signatures).toEqual([
      { kind: "crash", symbol: "RDMachine.connect()", signature: "crash SIG 11 70B89F27+0x285b8", versions: ["5.3.0", "5.2.0"], reports: 3, lastDay: today() },
      { kind: "crash", symbol: null, signature: "crash SIG 6 1C2D3E4F+0x1000", versions: ["5.3.0"], reports: 1, lastDay: today() },
    ]);
  });

  it("checks the filters", async () => {
    const jwt = await token();
    for (const query of [
      "?from=2026-12-01&to=2026-11-01",
      "?from=yesterday",
      "?to=never",
      "?from=2024-01-01&to=2026-01-01",
      "?min=0",
      "?min=-3",
      "?min=ten",
      "?channels=app%20store",
      "?version=latest",
    ]) {
      expect((await get(`/dashboard/api/summary${query}`, jwt)).status, query).toBe(400);
    }
  });

  it("leaves ingest outside", async () => {
    expect((await post([withNonce(samples[0], 900)])).status).toBe(200);
  });
});
