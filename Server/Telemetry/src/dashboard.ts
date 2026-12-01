// The dashboard: one page and one summary request. Cloudflare Access stands
// in front of /dashboard* and signs in the members of the Access group; this
// Worker checks Access's token again, so a gap in the Access application
// never opens the data. The summary (summary.ts) is built only from per-day
// cells that reach the minimum (?min= overrides the default): when the
// minimum is over 1, no two overlapping ranges differ by a day's cell under
// it. No report or crash item leaves the database.
import { createRemoteJWKSet, jwtVerify } from "jose";
import page from "./dashboard.html";
import { releaseChannels, summarize, type Row, type Run, type SummaryRequest } from "./summary";

export interface DashboardEnv {
  DB: D1Database;
  /** The Zero Trust team domain, e.g. https://<team>.cloudflareaccess.com. Not secret. */
  ACCESS_TEAM_DOMAIN?: string;
  /** The Access application's AUD tag. Not secret. */
  ACCESS_AUD?: string;
}

// One key set per team, kept for the isolate's life; jose refetches it when a token names a new key.
const keySets = new Map<string, ReturnType<typeof createRemoteJWKSet>>();

/** The signed-in email when the request carries a valid Access token for this application. */
async function viewer(request: Request, env: DashboardEnv): Promise<string | undefined> {
  const token = request.headers.get("cf-access-jwt-assertion");
  const team = env.ACCESS_TEAM_DOMAIN;
  if (!token || !team || !env.ACCESS_AUD) return undefined;
  let keys = keySets.get(team);
  if (!keys) keySets.set(team, (keys = createRemoteJWKSet(new URL("/cdn-cgi/access/certs", team))));
  try {
    const { payload } = await jwtVerify(token, keys, { issuer: team, audience: env.ACCESS_AUD, algorithms: ["RS256"], requiredClaims: ["exp", "iat"] });
    return typeof payload.email === "string" ? payload.email : "";
  } catch {
    return undefined;
  }
}

const isDay = (d: string) => /^\d{4}-\d{2}-\d{2}$/.test(d) && !Number.isNaN(Date.parse(d));
const utcDay = (date: Date) => date.toISOString().slice(0, 10);

export function parseMinimumCount(url: URL, fallback: number): number | null {
  const raw = url.searchParams.get("min");
  if (raw === null) return fallback;
  if (!/^[1-9]\d*$/.test(raw)) return null;
  const n = Number(raw);
  return Number.isSafeInteger(n) ? n : null;
}

/** The filters of a summary request, or why they are wrong. */
export function parseSummaryRequest(url: URL, defaultMinimumCount: number, today = utcDay(new Date())): SummaryRequest | string {
  const to = url.searchParams.get("to") ?? today;
  if (!isDay(to)) return "from and to are YYYY-MM-DD, from first";
  const from = url.searchParams.get("from") ?? utcDay(new Date(Date.parse(to) - 29 * 86_400_000));
  if (!isDay(from) || from > to) return "from and to are YYYY-MM-DD, from first";
  if (Date.parse(to) - Date.parse(from) > 366 * 86_400_000) return "from and to are at most 366 days apart";
  const minimumCount = parseMinimumCount(url, defaultMinimumCount);
  if (minimumCount === null) return "min is an integer >= 1";
  const channels = url.searchParams.get("channels")?.split(",").filter(Boolean) ?? releaseChannels;
  if (channels.length > 20 || !channels.every((c) => /^[A-Za-z]{1,32}$/.test(c))) return "channels is a comma-separated list of channel names";
  const version = url.searchParams.get("version") ?? "";
  if (!/^(\d{1,3}\.\d{1,3}\.\d{1,3}|other)?$/.test(version)) return "version is an app version such as 3.1.0";
  return { from, to, minimumCount, channels, version };
}

export async function dashboard(request: Request, url: URL, env: DashboardEnv, defaultMinimumCount: number): Promise<Response> {
  const email = await viewer(request, env);
  if (email === undefined) return new Response(null, { status: 403 });
  if (request.method !== "GET") return new Response(null, { status: 405 });
  if (url.pathname === "/dashboard/api/summary") {
    const query = parseSummaryRequest(url, defaultMinimumCount);
    if (typeof query === "string") return Response.json({ error: query }, { status: 400 });
    const run: Run = async (statements) =>
      (await env.DB.batch(statements.map(({ sql, params }) => env.DB.prepare(sql).bind(...params)))).map((result) => result.results as Row[]);
    return Response.json({ ...(await summarize(run, query)), viewer: email }, { headers: { "cache-control": "no-store" } });
  }
  if (url.pathname !== "/dashboard" && url.pathname !== "/dashboard/") return new Response(null, { status: 404 });
  const nonce = btoa(String.fromCharCode(...crypto.getRandomValues(new Uint8Array(16))));
  return new Response(page.replaceAll("{{nonce}}", nonce), {
    headers: {
      "content-type": "text/html; charset=utf-8",
      // IBM Plex, Carbon's typeface, comes from Google Fonts; the page falls back to system fonts without it.
      "content-security-policy": `default-src 'none'; script-src 'nonce-${nonce}'; style-src 'nonce-${nonce}' https://fonts.googleapis.com; font-src https://fonts.gstatic.com; connect-src 'self'; img-src data:; base-uri 'none'; form-action 'none'; frame-ancestors 'none'`,
      "cache-control": "no-store",
      "referrer-policy": "no-referrer",
      "x-content-type-options": "nosniff",
    },
  });
}
