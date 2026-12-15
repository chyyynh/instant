import { betterAuth } from "better-auth";
import { anonymous } from "better-auth/plugins/anonymous";
import { bearer } from "better-auth/plugins/bearer";

/// Who Apple's identity tokens are made out to: the app's bundle ID when it signs in natively
/// (iPhone), the Services ID grouped with it when it signs in through the browser (the Mac
/// download, where Apple doesn't allow the native way). Apple's id for a person is the same for both.
export const APPLE_APP = "app.instantcaptions.instant";
export const APPLE_WEB = "app.instantcaptions.instant.web";

export interface AuthOptions {
  /// Google's OAuth client, if signing in with Google is set up.
  googleClientID?: string;
  /// Development only (src/dev.ts): identity tokens are taken at their word, so signing in
  /// can be tried without the provider.
  unverifiedTokens?: boolean;
}

/// The accounts: Better Auth on D1. An account starts as a device that redeemed a code, with no
/// name, email or password (the anonymous plugin). Signing in with Apple or Google makes it a
/// person's: the same on their Mac and iPhone, with what the device's account had moved over to
/// it. The app sends its session token as a bearer token.
///
/// Every sign-in is by identity token, which the provider signs and Better Auth verifies: from
/// the system's Sign in with Apple, or from the provider's web page (index.ts). No authorization
/// code is exchanged, so there are no client secrets.
///
/// Its tables are migrations/0001_auth.sql; after changing the plugins, script/schema.mjs prints
/// them again.
export function createAuth(database: D1Database, secret: string, options: AuthOptions = {}) {
  return betterAuth({
    database,
    secret,
    baseURL: "https://api.instantcaptions.app",
    session: {
      // A device's account can't sign in again, so its session lasts as long as one may (400
      // days, the most a cookie's age can be), and a day's use renews it.
      expiresIn: 60 * 60 * 24 * 400,
      updateAge: 60 * 60 * 24,
    },
    advanced: { ipAddress: { disableIpTracking: true } },
    socialProviders: {
      apple: {
        clientId: APPLE_WEB,
        clientSecret: "",
        audience: [APPLE_APP, APPLE_WEB],
        // The provider's id for the person is all that's kept: no name or email is asked for,
        // and an address is made from the id, since an account needs one.
        mapProfileToUser: (profile) => ({ name: "", email: `${profile.sub}@apple.instantcaptions.app`, emailVerified: false }),
        ...(options.unverifiedTokens ? { verifyIdToken: async () => true } : {}),
      },
      ...(options.googleClientID ? {
        google: {
          clientId: options.googleClientID,
          clientSecret: "",
          mapProfileToUser: (profile) => ({ name: "", image: undefined, email: `${profile.sub}@google.instantcaptions.app`, emailVerified: false }),
          ...(options.unverifiedTokens ? { verifyIdToken: async () => true } : {}),
        },
      } : {}),
    },
    plugins: [
      anonymous({
        emailDomainName: "devices.instantcaptions.app",
        // A device with a code signs in: what it had goes to the person's account.
        onLinkAccount: ({ anonymousUser, newUser }) => moveAccount(database, anonymousUser.user.id, newUser.user.id),
      }),
      bearer(),
    ],
    telemetry: { enabled: false },
  });
}

export type Auth = ReturnType<typeof createAuth>;

/// Moves a device's plan, codes and use to the account it signed in to. A plan the account
/// already has stays, unless it's over.
export async function moveAccount(db: D1Database, from: string, to: string): Promise<void> {
  if (from === to) return;
  const now = Math.floor(Date.now() / 1000);
  await db.batch([
    db.prepare("delete from entitlement where user_id = ?1 and expires_at is not null and expires_at <= ?2").bind(to, now),
    db.prepare("update or ignore entitlement set user_id = ?1 where user_id = ?2").bind(to, from),
    db.prepare("update or ignore redemption set user_id = ?1 where user_id = ?2").bind(to, from),
    db.prepare("update usage_log set user_id = ?1 where user_id = ?2").bind(to, from),
  ]);
}
