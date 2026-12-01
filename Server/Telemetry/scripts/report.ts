// `make telemetry-report`: the dashboard's figures as text, worked out by the
// same code (src/summary.ts) from the deployed database.
//
//   bun scripts/report.ts [--from YYYY-MM-DD] [--to YYYY-MM-DD] [--channels appStore,testFlight,direct] [--version 3.1.0] [--min 1]
//
// The last 30 days of release channels by default, every cell shown (--min 1)
// as on the dashboard.
import { parseArgs } from "node:util";
import { releaseChannels, summarize, type Share } from "../src/summary";
import { d1 } from "./d1";
import { table } from "./table";

const { values } = parseArgs({
  options: {
    from: { type: "string" },
    to: { type: "string" },
    channels: { type: "string", default: releaseChannels.join(",") },
    version: { type: "string", default: "" },
    min: { type: "string", default: "1" },
  },
});
const day = (offset: number) => new Date(Date.now() + offset * 86_400_000).toISOString().slice(0, 10);
const to = values.to ?? day(0);
const from = values.from ?? new Date(Date.parse(`${to}T00:00:00Z`) - 29 * 86_400_000).toISOString().slice(0, 10);
const s = await summarize(d1, { from, to, channels: values.channels.split(","), version: values.version, minimumCount: Number(values.min) });

const int = (n: number) => Math.round(n).toLocaleString("en-US");
const percent = (part: number, whole: number) => (whole ? `${((part / whole) * 100).toFixed(part / whole < 0.1 ? 1 : 0)}%` : "–");
const per100 = (n: number, days: number) => (days ? ((n / days) * 100).toFixed(1) : "–");
const heading = (title: string) => console.log(`\n${title}\n${"─".repeat(title.length)}`);
const median = (buckets: Share[]) => {
  const total = buckets.reduce((n, b) => n + b.count, 0);
  let seen = 0;
  return buckets.find((b) => (seen += b.count) * 2 >= total)?.name;
};
const features: Record<string, string> = {
  "counts.terminalSessionsOpened": "Terminal",
  "counts.sftpBrowsed": "File browser",
  "counts.fileTransfers": "File transfers",
  "counts.editorOpened": "Editor",
  "counts.monitorOpened": "Server monitor",
  "counts.vncSessions": "VNC",
  "counts.uuRemoteSessions": "UU Remote",
  "counts.snippetsRun": "Snippets",
  "portForwardsStarted.local": "Port forward, local",
  "portForwardsStarted.remote": "Port forward, remote",
  "portForwardsStarted.dynamic": "Port forward, SOCKS",
};
const countBucket: Record<string, string> = { 1: "1", 2: "2–5", 6: "6–20", 21: "21–100", 101: "over 100" };
const transports: Record<string, string> = { direct: "Direct", proxyJump: "Jump host", cloudflareAccess: "Cloudflare Access", uuRemote: "UU Remote" };
// The dashboard's names for MetricKit's steps, each the lower bound of its bucket.
const steps: Record<string, Record<string, string>> = {
  ms: { 0: "under 100 ms", 100: "100–300 ms", 300: "300 ms – 1 s", 1000: "1–3 s", 3000: "3–10 s", 10000: "10–30 s", 30000: "30 s or more" },
  MB: { 0: "under 50 MB", 50: "50–100 MB", 100: "100–250 MB", 250: "250–500 MB", 500: "500 MB – 1 GB", 1000: "1–2 GB", 2000: "2–4 GB", 4000: "4–8 GB", 8000: "8 GB or more" },
  s: { 0: "under 10 s", 10: "10 s – 1 min", 60: "1–5 min", 300: "5–30 min", 1800: "30–60 min", 3600: "1–4 h", 14400: "4 h or more" },
  latency: { under100ms: "under 100 ms", under300ms: "100–300 ms", under1s: "300 ms – 1 s", under3s: "1–3 s", over3s: "3 s or more" },
};
const performance: Record<string, [string, Record<string, string>]> = {
  launchTime: ["Launch time", steps.ms],
  hangTime: ["Hang time", steps.ms],
  peakMemory: ["Peak memory", steps.MB],
  cpuTime: ["CPU time", steps.s],
  diskWrites: ["Disk writes", steps.MB],
  connectLatency: ["Sign-in time", steps.latency],
};

console.log(`Rayon telemetry, ${s.from} to ${s.to} (UTC days), ${s.channels.join(", ")}, ${s.version || "all versions"}`);
console.log(`${int(s.deviceDays)} device-days, ${int(s.schema2DeviceDays)} of them on report schema 2. Cells under ${s.minimumCount} left out.`);

heading("Audience");
const a = s.audience;
const lastWhole = (periods: typeof a.weeks) => periods.filter((p) => p.flaggedDeviceDays > 0).at(-1);
const week = lastWhole(a.weeks);
const month = lastWhole(a.months);
console.log(
  table(
    ["Figure", "Value", "Note"],
    [
      ["Engaged devices per day", a.engagedPerDay === null ? "–" : a.engagedPerDay.toFixed(1), `${a.openedPerDay?.toFixed(1) ?? "–"} a day had Rayon running; ${a.fullDays} full days`],
      ["Weekly active devices", week ? int(week.count) : "–", week ? `${week.start} to ${week.end}, ${percent(week.flaggedDeviceDays, week.deviceDays)} of its reports on schema 2` : "needs schema 2"],
      ["Monthly active devices", month ? int(month.count) : "–", month ? `${month.start.slice(0, 7)}, ${percent(month.flaggedDeviceDays, month.deviceDays)} of its reports on schema 2` : "needs schema 2"],
      ["New devices", s.schema2DeviceDays ? int(a.newDevices) : "–", "first engaged day ever, in this view"],
    ],
  ),
);
for (const name of ["platform", "appVersion", "channel"] as const) {
  console.log(`\n${table([name === "appVersion" ? "Version" : name[0].toUpperCase() + name.slice(1), "Device-days", "Share"], a.breakdowns[name].map((r) => [r.name, int(r.count), percent(r.count, s.deviceDays)]))}`);
}

heading("Stability, per 100 device-days");
console.log(
  table(
    ["Version", "Device-days", "Crashes", "per 100", "Hangs", "per 100"],
    s.stability.versions.map((v) => [v.version, int(v.deviceDays), int(v.crashes), per100(v.crashes, v.deviceDays), int(v.hangs), per100(v.hangs, v.deviceDays)]),
  ),
);
if (s.stability.signatures.length) {
  console.log(
    `\n${table(
      ["Reports", "Kind", "Versions", "Last seen", "Function or signature"],
      s.stability.signatures.slice(0, 15).map((g) => [g.reports, g.kind, g.versions.join(", "), g.lastDay, g.symbol ?? g.signature]),
    )}`,
  );
}

heading("Connections the person opened (schema 2)");
const c = s.connections;
console.log(`Device-days with a failed connection: ${int(c.failed)} of ${int(c.attempted)} that opened one (${percent(c.failed, c.attempted)}).\n`);
console.log(
  table(
    ["Transport", "Opened", "Failed", "Share", "Reasons"],
    c.transports.map((t) => [transports[t.transport] ?? t.transport, int(t.attempted), int(t.failed), percent(t.failed, t.attempted), t.outcomes.map((o) => `${o.name} ${o.count}`).join(", ") || "–"]),
  ),
);

heading(`Feature reach, of ${int(s.features.engagedDeviceDays)} engaged device-days`);
console.log(
  table(
    ["Feature", "Device-days", "Reach", "Times a day (median)"],
    s.features.rows.map((f) => [features[f.name] ?? f.name, int(f.deviceDays), percent(f.deviceDays, s.features.engagedDeviceDays), countBucket[median(f.buckets.filter((b) => b.name !== "0")) ?? ""] ?? "–"]),
  ),
);

heading("Setup");
const schema2 = s.schema2DeviceDays;
console.log(`iCloud sync on ${int(s.setup.iCloudSync)} device-days (${percent(s.setup.iCloudSync, s.deviceDays)}), a custom terminal theme on ${int(s.setup.customTheme)} (${percent(s.setup.customTheme, s.deviceDays)}).\n`);
console.log(table(["Saved servers by transport", "Device-days with one", "Share of schema 2"], s.setup.hostsByTransport.map((r) => [transports[r.name] ?? r.name, int(r.count), percent(r.count, schema2)])));

heading("Performance, median of the device-days");
console.log(
  table(
    ["Figure", "Median", "Device-days"],
    s.performance.map((p) => {
      const [title, names] = performance[p.name] ?? [p.name, {}];
      const value = median(p.buckets);
      return [title, value === undefined ? "–" : (names[value] ?? value), int(p.buckets.reduce((n, b) => n + b.count, 0))];
    }),
  ),
);
