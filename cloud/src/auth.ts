import { betterAuth } from "better-auth";
import { anonymous } from "better-auth/plugins/anonymous";
import { bearer } from "better-auth/plugins/bearer";

/// The app's bundle ID, on Mac and iPhone alike: who Apple's identity tokens are made out to.
const APP = "app.instantcaptions.instant";

export interface AuthOptions {
  /// Development only (src/dev.ts): identity tokens are taken at their word, so signing in
  /// with Apple can be tried without an Apple device.
  unverifiedAppleTokens?: boolean;
}

/// The accounts: Better Auth on D1. An account starts as a device that redeemed a code, with no
/// name, email or password (the anonymous plugin). Signing in with Apple makes it a person's:
/// the same on their Mac and iPhone, with what the device's account had moved over to it. The
/// app sends its session token as a bearer token.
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
        // The app signs in natively and sends the identity token, made out to its bundle ID.
        // There is no web sign-in, so no Services ID or client secret.
        clientId: APP,
        clientSecret: "",
        appBundleIdentifier: APP,
        // Apple's id for the person is all that's kept: the app asks for no name or email, and
        // an address is made from the id, since an account needs one.
        mapProfileToUser: (profile) => ({ name: "", email: `${profile.sub}@apple.instantcaptions.app`, emailVerified: false }),
        ...(options.unverifiedAppleTokens ? { verifyIdToken: async () => true } : {}),
      },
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
async function moveAccount(db: D1Database, from: string, to: string): Promise<void> {
  if (from === to) return;
  const now = Math.floor(Date.now() / 1000);
  await db.batch([
    db.prepare("delete from entitlement where user_id = ?1 and expires_at is not null and expires_at <= ?2").bind(to, now),
    db.prepare("update or ignore entitlement set user_id = ?1 where user_id = ?2").bind(to, from),
    db.prepare("update or ignore redemption set user_id = ?1 where user_id = ?2").bind(to, from),
    db.prepare("update usage_log set user_id = ?1 where user_id = ?2").bind(to, from),
  ]);
}
