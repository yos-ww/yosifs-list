/**
 * Talking to the Supabase database from the browser.
 * The URL and publishable key are PUBLIC by design (safe to ship in the page);
 * Row Level Security in the database only allows reading. The secret key never lives here.
 */
const SUPABASE_URL =
  process.env.NEXT_PUBLIC_SUPABASE_URL ?? "https://tayeprbksqdopengwbfh.supabase.co";
const SUPABASE_KEY =
  process.env.NEXT_PUBLIC_SUPABASE_PUBLISHABLE_KEY ?? "sb_publishable_gJ1JtTAexp32ZqAiWTWaKA_RCU4lc8t";

const headers = { apikey: SUPABASE_KEY, "Content-Type": "application/json" };

async function check(res: Response) {
  if (!res.ok) throw new Error(`Database error ${res.status}: ${await res.text()}`);
  return res.json();
}

/**
 * Read rows from a table, e.g. select("stores", "id,name"). `filter` is extra PostgREST query text,
 * e.g. "price_fixed_at=not.is.null".
 */
export async function select<T>(
  table: string,
  columns: string,
  signal?: AbortSignal,
  filter?: string,
): Promise<T[]> {
  const res = await fetch(
    `${SUPABASE_URL}/rest/v1/${table}?select=${columns}${filter ? `&${filter}` : ""}`,
    { headers, signal },
  );
  return check(res);
}

/** Add a row to a table the public may write to (e.g. "reports"). Nothing is read back. */
export async function insert(table: string, row: object): Promise<void> {
  const res = await fetch(`${SUPABASE_URL}/rest/v1/${table}`, {
    method: "POST",
    headers: { ...headers, Prefer: "return=minimal" },
    body: JSON.stringify(row),
  });
  if (!res.ok) {
    // A limit set in the database ("Too many reports right now…") comes back as a message to show.
    const body = await res.json().catch(() => null);
    throw new Error(body?.code === "P0001" && body.message ? body.message : `Database error ${res.status}`);
  }
}

/**
 * Call a database function, e.g. rpc("search_list", { queries: ["milk"] }).
 * `token` (from signIn) calls it as the signed-in owner, for the /admin functions.
 */
export async function rpc<T>(fn: string, args: object, signal?: AbortSignal, token?: string): Promise<T> {
  const res = await fetch(`${SUPABASE_URL}/rest/v1/rpc/${fn}`, {
    method: "POST",
    headers: token ? { ...headers, Authorization: `Bearer ${token}` } : headers,
    body: JSON.stringify(args),
    signal,
  });
  if (!res.ok) {
    const body = await res.json().catch(() => null);
    const err = new Error(body?.message ?? `Database error ${res.status}`) as Error & { status?: number };
    err.status = res.status;
    throw err;
  }
  return res.json();
}

/**
 * Sign in with a username and password. Accounts use a made-up email behind the scenes
 * (username "admin" → admin@users.yosifs-list.vercel.app); no email is ever sent.
 * Returns a token that lasts about an hour.
 */
export async function signIn(username: string, password: string): Promise<string> {
  const email = `${username.trim().toLowerCase()}@users.yosifs-list.vercel.app`;
  const res = await fetch(`${SUPABASE_URL}/auth/v1/token?grant_type=password`, {
    method: "POST",
    headers,
    body: JSON.stringify({ email, password }),
  });
  if (!res.ok) throw new Error("Wrong username or password.");
  const body = (await res.json()) as { access_token: string };
  return body.access_token;
}
