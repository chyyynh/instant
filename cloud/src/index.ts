import { createAuth, type Auth, type AuthOptions } from "./auth";

/// Instant's cloud: accounts, what each may use, and keys for cloud speech.
///
///   POST /v1/redeem        { code }                  a code gives the account a plan; without
///                                                    an account, this device becomes one
///   POST /v1/signin/apple  { identityToken, nonce }  the person's account, the same on each of
///                                                    their devices; a device's account moves into it
///   POST /v1/signout                                 ends this device's session
///   GET  /v1/account                                 the plan and this month's use
///   POST /v1/account/delete                          deletes the account and what it has
///   POST /v1/speech/key                              a short-lived Soniox key; the app streams
///                                                    audio straight to Soniox, so none comes through here
///
/// A session token goes in Authorization: Bearer <token>; redeeming and signing in also work
/// without one, and return one. Errors are { error: <code> } with a 4xx or 5xx status.
export interface Env {
  DB: D1Database;
  REDEEM_LIMIT: RateLimit;
  BETTER_AUTH_SECRET: string;
  /// The project key temporary keys are issued from. Never sent to the app.
  SONIOX_API_KEY?: string;
}

const SONIOX = "https://api.soniox.com/v1";
/// A temporary key opens streams this long; a stream already open goes on.
const KEY_SECONDS = 120;
/// Soniox's longest stream.
const MAX_STREAM_SECONDS = 18_000;
/// The usage logs are read again when they're this old.
const USAGE_STALE_SECONDS = 60;

/// The Worker. `options` are the same everywhere but in development (src/dev.ts).
export function worker(options: AuthOptions = {}) {
  return {
    async fetch(request: Request, env: Env): Promise<Response> {
      const url = new URL(request.url);
      const route = `${request.method} ${url.pathname}`;
      try {
        const auth = createAuth(env.DB, env.BETTER_AUTH_SECRET, options);
        switch (route) {
          case "POST /v1/redeem": return await redeem(request, env, auth);
          case "POST /v1/signin/apple": return await signInWithApple(request, env, auth);
          case "POST /v1/signout": return await signOut(request, auth);
          case "GET /v1/account": return await account(request, env, auth);
          case "POST /v1/account/delete": return await deleteAccount(request, env, auth);
          case "POST /v1/speech/key": return await speechKey(request, env, auth);
          default: return json({ error: "not_found" }, 404);
        }
      } catch (error) {
        if (error instanceof Failure) return json({ error: error.code }, error.status);
        console.error(route, error);
        return json({ error: "server" }, 500);
      }
    },

    async scheduled(_: ScheduledController, env: Env): Promise<void> {
      await syncUsage(env, true);
    },
  } satisfies ExportedHandler<Env>;
}

export default worker();

class Failure extends Error {
  constructor(readonly code: string, readonly status: number) {
    super(code);
  }
}

function json(body: unknown, status = 200): Response {
  return Response.json(body, { status, headers: { "cache-control": "no-store" } });
}

const now = () => Math.floor(Date.now() / 1000);

/// The account the request's bearer token belongs to, if any.
async function userID(request: Request, auth: Auth): Promise<string | null> {
  if (!request.headers.has("authorization")) return null;
  const session = await auth.api.getSession({ headers: request.headers });
  return session?.user.id ?? null;
}

async function signedIn(request: Request, auth: Auth): Promise<string> {
  const id = await userID(request, auth);
  if (!id) throw new Failure("signed_out", 401);
  return id;
}

// MARK: - Plans

interface Entitlement {
  plan: string;
  monthly_seconds: number;
  expires_at: number | null;
}

async function entitlement(env: Env, user: string): Promise<Entitlement | null> {
  const row = await env.DB.prepare("select plan, monthly_seconds, expires_at from entitlement where user_id = ?")
    .bind(user).first<Entitlement>();
  if (!row || (row.expires_at !== null && row.expires_at <= now())) return null;
  return row;
}

/// The start of this month and of the next (UTC), in Unix seconds.
function month(): [number, number] {
  const date = new Date();
  const start = Date.UTC(date.getUTCFullYear(), date.getUTCMonth(), 1);
  const end = Date.UTC(date.getUTCFullYear(), date.getUTCMonth() + 1, 1);
  return [start / 1000, end / 1000];
}

async function usedSeconds(env: Env, user: string): Promise<number> {
  const row = await env.DB.prepare("select coalesce(sum(audio_ms), 0) as ms from usage_log where user_id = ? and ended_at >= ?")
    .bind(user, month()[0]).first<{ ms: number }>();
  return Math.ceil((row?.ms ?? 0) / 1000);
}

async function summary(env: Env, user: string) {
  const plan = await entitlement(env, user);
  const apple = await env.DB.prepare("select 1 from account where userId = ? and providerId = 'apple'").bind(user).first();
  return {
    // Signed in with Apple: a person's account, not just this device's.
    signedIn: apple !== null,
    plan: plan?.plan ?? null,
    monthlySeconds: plan?.monthly_seconds ?? 0,
    usedSeconds: plan ? await usedSeconds(env, user) : 0,
    expiresAt: plan?.expires_at ?? null,
    periodEnd: month()[1],
  };
}

async function account(request: Request, env: Env, auth: Auth): Promise<Response> {
  const user = await signedIn(request, auth);
  await syncUsage(env, false).catch((error) => console.error("usage", error));
  return json(await summary(env, user));
}

// MARK: - Signing in

async function signInWithApple(request: Request, env: Env, auth: Auth): Promise<Response> {
  const body = await request.json<{ identityToken?: unknown; nonce?: unknown }>().catch(() => null);
  if (typeof body?.identityToken !== "string" || typeof body.nonce !== "string") throw new Failure("bad_request", 400);
  // With a device's session in the request, what the device had moves to the account (auth.ts).
  const signedIn = await auth.api.signInSocial({
    body: { provider: "apple", idToken: { token: body.identityToken, nonce: body.nonce } },
    headers: request.headers,
  }).catch((error) => {
    console.error("apple sign-in", error);
    throw new Failure("apple", 401);
  });
  if (!("token" in signedIn) || !signedIn.token) throw new Failure("apple", 401);
  // The identity token has done its work; it isn't kept.
  await env.DB.prepare("update account set idToken = null where userId = ? and providerId = 'apple'").bind(signedIn.user.id).run();
  return json({ token: signedIn.token, account: await summary(env, signedIn.user.id) });
}

async function signOut(request: Request, auth: Auth): Promise<Response> {
  await auth.api.signOut({ headers: request.headers }).catch(() => null);
  return json({});
}

/// The account, its sessions on every device, its plan and its use, gone.
async function deleteAccount(request: Request, env: Env, auth: Auth): Promise<Response> {
  const user = await signedIn(request, auth);
  await env.DB.batch([
    env.DB.prepare("delete from usage_log where user_id = ?").bind(user),
    env.DB.prepare('delete from "user" where id = ?').bind(user),
  ]);
  return json({});
}

/// Codes are compared without case, spaces or dashes.
function normalized(code: unknown): string {
  return typeof code === "string" ? code.toUpperCase().replace(/[^A-Z0-9]/g, "") : "";
}

async function redeem(request: Request, env: Env, auth: Auth): Promise<Response> {
  const address = request.headers.get("cf-connecting-ip") ?? "";
  if (!(await env.REDEEM_LIMIT.limit({ key: address })).success) throw new Failure("too_many", 429);

  const body = await request.json<{ code?: unknown }>().catch(() => ({ code: undefined }));
  const code = normalized(body.code);
  if (code.length < 8 || code.length > 64) throw new Failure("bad_code", 400);
  const found = await env.DB.prepare("select plan, monthly_seconds, days, max_uses, uses from code where code = ?")
    .bind(code).first<{ plan: string; monthly_seconds: number; days: number | null; max_uses: number; uses: number }>();
  if (!found) throw new Failure("bad_code", 400);

  // An account is made only for a code that exists, so there are none without one.
  let user = await userID(request, auth);
  let token: string | undefined;
  const again = user && await env.DB.prepare("select 1 from redemption where code = ? and user_id = ?").bind(code, user).first();
  if (!again) {
    if (found.uses >= found.max_uses) throw new Failure("code_used", 409);
    if (!user) {
      const created = await auth.api.signInAnonymous();
      if (!created) throw new Failure("server", 500);
      user = created.user.id;
      token = created.token;
    }
    // Counted first, and only while a use is left, so two devices can't take the last one.
    const taken = await env.DB.prepare("update code set uses = uses + 1 where code = ? and uses < max_uses").bind(code).run();
    if (taken.meta.changes !== 1) throw new Failure("code_used", 409);
    const time = now();
    await env.DB.batch([
      env.DB.prepare("insert into redemption (code, user_id, redeemed_at) values (?, ?, ?)").bind(code, user, time),
      env.DB.prepare(`insert into entitlement (user_id, plan, monthly_seconds, expires_at, source, updated_at)
                      values (?1, ?2, ?3, ?4, 'code', ?5)
                      on conflict (user_id) do update set plan = ?2, monthly_seconds = ?3, expires_at = ?4, source = 'code', updated_at = ?5`)
        .bind(user, found.plan, found.monthly_seconds, found.days === null ? null : time + found.days * 86_400, time),
    ]);
  }
  return json({ token, account: await summary(env, user!) });
}

// MARK: - Cloud speech

async function speechKey(request: Request, env: Env, auth: Auth): Promise<Response> {
  const user = await signedIn(request, auth);
  const plan = await entitlement(env, user);
  if (!plan) throw new Failure("no_plan", 403);
  if (!env.SONIOX_API_KEY) throw new Failure("unavailable", 503);
  await syncUsage(env, false).catch((error) => console.error("usage", error));
  const left = plan.monthly_seconds - await usedSeconds(env, user);
  if (left <= 0) throw new Failure("quota", 403);

  const response = await fetch(`${SONIOX}/auth/temporary-api-key`, {
    method: "POST",
    headers: { authorization: `Bearer ${env.SONIOX_API_KEY}`, "content-type": "application/json" },
    body: JSON.stringify({
      usage_type: "transcribe_websocket",
      expires_in_seconds: KEY_SECONDS,
      // Soniox logs every stream opened with the key under this, which is how use is counted.
      client_reference_id: user,
      // A stream ends when the month's time is used up; the app comes back for another key.
      max_session_duration_seconds: Math.min(Math.max(left, 60), MAX_STREAM_SECONDS),
    }),
  });
  if (!response.ok) {
    console.error("soniox key", response.status, await response.text());
    throw new Failure("unavailable", 503);
  }
  const key = await response.json<{ api_key: string; expires_at: string }>();
  return json({ key: key.api_key, expiresAt: key.expires_at });
}

interface UsageLog {
  uuid: string;
  client_reference_id: string | null;
  end_time: string;
  input_audio_duration_ms: number | null;
}

/// Reads Soniox's usage logs since the last time into usage_log. A stream is logged when it
/// ends, so one still going isn't counted yet.
async function syncUsage(env: Env, force: boolean): Promise<void> {
  if (!env.SONIOX_API_KEY) return;
  const state = await env.DB.prepare("select through, at from usage_sync where id = 1").first<{ through: string | null; at: number }>();
  if (!force && state && now() - state.at < USAGE_STALE_SECONDS) return;
  await env.DB.prepare("update usage_sync set at = ? where id = 1").bind(now()).run();

  // From a little before the last log read (a log can arrive late; rows are kept once, by
  // uuid), or the start of the month, and no more than the 31 days Soniox allows.
  const earliest = Date.now() - 30 * 86_400_000;
  const from = state?.through ? Date.parse(state.through) - 600_000 : month()[0] * 1000;
  const query = new URLSearchParams({
    start_time: new Date(Math.max(from, earliest)).toISOString(),
    end_time: new Date(Date.now() + 60_000).toISOString(),
  });
  let through = state?.through ?? null;
  for (let page = 0; page < 20; page++) {
    const response = await fetch(`${SONIOX}/usage-logs?${query}`, { headers: { authorization: `Bearer ${env.SONIOX_API_KEY}` } });
    if (!response.ok) throw new Error(`usage logs ${response.status}: ${await response.text()}`);
    const body = await response.json<{ usage_logs: UsageLog[]; next_page_cursor: string | null }>();
    const rows = body.usage_logs.filter((log) => log.client_reference_id && log.input_audio_duration_ms);
    if (rows.length) {
      await env.DB.batch(rows.map((log) =>
        env.DB.prepare("insert or ignore into usage_log (uuid, user_id, ended_at, audio_ms) values (?, ?, ?, ?)")
          .bind(log.uuid, log.client_reference_id, Math.floor(Date.parse(log.end_time) / 1000), log.input_audio_duration_ms)));
    }
    for (const log of body.usage_logs) if (!through || log.end_time > through) through = log.end_time;
    if (!body.next_page_cursor) break;
    query.set("cursor", body.next_page_cursor);
  }
  if (through) await env.DB.prepare("update usage_sync set through = ? where id = 1").bind(through).run();
}
