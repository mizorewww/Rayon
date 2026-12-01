// Runs statements on the deployed database with `cf d1 query`, signed in as
// `cf` is (`cf auth login`), so the scripts need no Access login or secret.
import { execFileSync } from "node:child_process";
import type { Row, Run } from "../src/summary";

/** The database in cloudflare.config.ts. */
const database = "90d72dcf-b4c1-4bb8-8322-5ee7ae53757a";

export const d1: Run = async (statements) => {
  // The API takes each parameter as a string; the queries cast where they need a number.
  const batch = statements.map(({ sql, params }) => ({ sql, params: params.map(String) }));
  const output = execFileSync("cf", ["d1", "query", database, "--quiet", "--batch", JSON.stringify(batch)], {
    encoding: "utf8",
    env: { ...process.env, CF_SEND_TELEMETRY: "false" },
    maxBuffer: 256 << 20,
  });
  return (JSON.parse(output) as { results: Row[] }[]).map((result) => result.results);
};
