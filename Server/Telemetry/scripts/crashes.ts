// `make telemetry-crashes`: names the function each crash and hang stopped
// in, then lists the stored items by function.
//
// For every item without a symbol it finds the dSYM of the item's first app
// frame (the frame its signature names) by the binary's UUID, asks atos for
// the function and writes it to crashes.symbol, which the dashboard groups
// by. The names are Rayon's own code and the frameworks it ships.
//
// dSYMs are looked up in ~/Library/Caches/Rayon/dSYMs and the folders given
// with --dsyms, then with Spotlight, which finds Xcode archives such as the
// ones testflight.sh keeps, then on GitHub: the release v<version> for a
// direct build, the nightly workflow's artifacts for a nightly one. What is
// downloaded stays in the cache.
//
//   bun scripts/crashes.ts [--dsyms <folder>]...
import { execFileSync } from "node:child_process";
import { existsSync, mkdirSync, rmSync } from "node:fs";
import { homedir } from "node:os";
import { join } from "node:path";
import { parseArgs } from "node:util";
import type { Diagnostic } from "../src/schema";
import { signatureFrame } from "../src/signature";
import { d1 } from "./d1";
import { table } from "./table";

const cache = join(homedir(), "Library/Caches/Rayon/dSYMs");
/** Nightly runs to look through for one build, newest first from the day it crashed. */
const nightlyRunsSearched = 14;

const output = (command: string, args: string[]) =>
  execFileSync(command, args, { encoding: "utf8", maxBuffer: 256 << 20, stdio: ["ignore", "pipe", "pipe"] });
const attempt = (command: string, args: string[]) => {
  try {
    return output(command, args);
  } catch {
    return undefined;
  }
};

type Binary = { path: string; arch: string };

/** The binaries inside the dSYMs under a folder, by UUID. */
class Binaries {
  private byUUID = new Map<string, Binary>();
  private seen = new Set<string>();

  add(folder: string) {
    if (this.seen.has(folder) || !existsSync(folder)) return;
    this.seen.add(folder);
    const dSYMs = output("find", [folder, "-name", "*.dSYM", "-prune"]).split("\n").filter(Boolean);
    if (dSYMs.length === 0) return;
    for (const line of (attempt("xcrun", ["dwarfdump", "--uuid", ...dSYMs]) ?? "").split("\n")) {
      const match = /^UUID: ([0-9A-F-]{36}) \(([^)]+)\) (.+)$/.exec(line);
      if (match) this.byUUID.set(match[1], { arch: match[2], path: match[3] });
    }
  }

  get(uuid: string) {
    return this.byUUID.get(uuid);
  }
}

/** Unzips every .zip under a folder next to itself. */
function unzipAll(folder: string) {
  for (const zip of output("find", [folder, "-name", "*.zip"]).split("\n").filter(Boolean)) {
    output("ditto", ["-x", "-k", zip, zip.replace(/\.zip$/, "")]);
    rmSync(zip);
  }
}

/** Downloads the dSYMs a direct build was released with. Reports say 3.1.0 where the tag is v3.1. */
function fromRelease(version: string, binaries: Binaries) {
  const tag = `v${version.replace(/\.0$/, "")}`;
  const folder = join(cache, tag);
  if (!existsSync(folder)) {
    // Releases up to 3.1 have none; tried again next time, in case it was the network.
    if (attempt("gh", ["release", "download", tag, "--pattern", "Rayon-*-dSYMs.zip", "--dir", folder]) === undefined) {
      rmSync(folder, { recursive: true, force: true });
      return;
    }
    unzipAll(folder);
  }
  binaries.add(folder);
}

let nightlyRuns: { databaseId: number; createdAt: string }[] | undefined;

/** Downloads nightly builds' dSYMs, newest first from the crash's day, until one has the binary. */
function fromNightly(uuid: string, day: string, binaries: Binaries) {
  nightlyRuns ??= JSON.parse(
    attempt("gh", ["run", "list", "--workflow", "nightly.yml", "--status", "success", "--limit", "100", "--json", "databaseId,createdAt"]) ?? "[]",
  );
  for (const run of nightlyRuns!.filter((r) => r.createdAt.slice(0, 10) <= day).slice(0, nightlyRunsSearched)) {
    const folder = join(cache, `nightly-${run.databaseId}`);
    if (!existsSync(folder)) {
      // A run older than the dSYM artifacts, or past their 90 days, is left empty and not tried again.
      mkdirSync(folder, { recursive: true });
      if (attempt("gh", ["run", "download", String(run.databaseId), "--name", "Rayon-nightly-dSYMs", "--dir", folder]) !== undefined) unzipAll(folder);
    }
    binaries.add(folder);
    if (binaries.get(uuid)) return;
  }
}

/** The function at each offset into the binary's text segment, or undefined where atos finds none. */
function functionsAt(binary: Binary, offsets: number[]): { name?: string; location?: string }[] {
  // atos takes addresses at a load address of our choosing; only their offsets matter.
  const load = 0x100000000;
  const lines = output("xcrun", [
    "atos",
    "-o",
    binary.path,
    "-arch",
    binary.arch,
    "-l",
    `0x${load.toString(16)}`,
    ...offsets.map((offset) => `0x${(load + offset).toString(16)}`),
  ]).split("\n");
  // "RDMachine.connect() (in Rayon) (RDMachine+SSH.swift:120)", or the bare address.
  return offsets.map((_, i) => {
    const match = /^(.+?) \(in [^)]+\)(?: \((.+)\))?$/.exec(lines[i] ?? "");
    // Code the compiler made has no line: "(<compiler-generated>:0)".
    return match && !/^0x[0-9a-f]+$/i.test(match[1]) ? { name: match[1], location: match[2]?.endsWith(":0") ? undefined : match[2] } : {};
  });
}

type Item = { id: number; day: string; channel: string; version: string; item: string };

const { values } = parseArgs({ options: { dsyms: { type: "string", multiple: true } } });
mkdirSync(cache, { recursive: true });
const binaries = new Binaries();
for (const folder of [cache, ...(values.dsyms ?? [])]) binaries.add(folder);

const [unnamed] = (await d1([{ sql: "SELECT id, day, channel, app_version AS version, item FROM crashes WHERE symbol IS NULL", params: [] }])) as Item[][];

// The frames to name, by binary.
const builds = new Map<string, { channel: string; version: string; day: string; frames: { id: number; offset: number }[] }>();
for (const row of unnamed) {
  const frame = signatureFrame(JSON.parse(row.item) as Diagnostic);
  if (!frame) continue;
  const uuid = frame.binaryUUID.toUpperCase();
  const build = builds.get(uuid) ?? { channel: row.channel, version: row.version, day: row.day, frames: [] };
  build.day = build.day > row.day ? build.day : row.day;
  build.frames.push({ id: row.id, offset: frame.offset });
  builds.set(uuid, build);
}

const updates: { sql: string; params: string[] }[] = [];
const named: string[][] = [];
const missing: string[][] = [];
for (const [uuid, build] of builds) {
  if (!binaries.get(uuid)) {
    for (const path of (attempt("mdfind", [`com_apple_xcode_dsym_uuids == ${uuid}`]) ?? "").split("\n").filter(Boolean)) binaries.add(path);
  }
  if (!binaries.get(uuid) && build.channel === "direct") fromRelease(build.version, binaries);
  if (!binaries.get(uuid) && build.channel === "nightly") fromNightly(uuid, build.day, binaries);
  const binary = binaries.get(uuid);
  if (!binary) {
    missing.push([uuid, build.version, build.channel, String(build.frames.length)]);
    continue;
  }
  const offsets = [...new Set(build.frames.map((f) => f.offset))];
  const functions = new Map(functionsAt(binary, offsets).map((f, i) => [offsets[i], f]));
  for (const { id, offset } of build.frames) {
    const { name, location } = functions.get(offset)!;
    if (!name) continue;
    updates.push({ sql: "UPDATE crashes SET symbol = ?1 WHERE id = CAST(?2 AS INTEGER)", params: [name, String(id)] });
    named.push([String(id), build.version, build.channel, `${name}${location ? `  ${location}` : ""}`]);
  }
}
for (let i = 0; i < updates.length; i += 50) await d1(updates.slice(i, i + 50));

if (named.length) console.log(`Named ${named.length} of ${unnamed.length} items:\n\n${table(["Item", "Version", "Channel", "Function"], named)}\n`);
else console.log(`No new names for the ${unnamed.length} items without one.\n`);
if (missing.length) console.log(`No dSYM for:\n\n${table(["Binary", "Version", "Channel", "Items"], missing)}\n`);

const [groups] = (await d1([
  {
    // As the dashboard counts them: reports, not items, so a crash loop counts once.
    sql: `SELECT kind, COALESCE(symbol, signature) AS name, COUNT(DISTINCT COALESCE(NULLIF(report, ''), 'row ' || id)) AS reports,
                 GROUP_CONCAT(DISTINCT app_version) AS versions, GROUP_CONCAT(DISTINCT channel) AS channels, MAX(day) AS lastDay
          FROM crashes GROUP BY 1, 2 ORDER BY 3 DESC, 6 DESC`,
    params: [],
  },
])) as { kind: string; name: string; reports: number; versions: string; channels: string; lastDay: string }[][];
console.log(
  groups.length
    ? `Crashes and hangs of the last 90 days, by function (or signature, before it has one):\n\n${table(
        ["Reports", "Kind", "Versions", "Channels", "Last seen", "Function"],
        groups.map((g) => [g.reports, g.kind, g.versions, g.channels, g.lastDay, g.name]),
      )}`
    : "No crash or hang stored.",
);
