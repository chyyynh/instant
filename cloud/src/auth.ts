import { betterAuth } from "better-auth";
import { anonymous } from "better-auth/plugins/anonymous";
import { bearer } from "better-auth/plugins/bearer";

/// The accounts: Better Auth on D1. For now an account is a device that redeemed a code, with no
/// name, email or password (the anonymous plugin); the app sends its session token as a bearer
/// token. Signing in for real can be added here later and linked to these accounts.
///
/// Its tables are migrations/0001_auth.sql; after changing the plugins, script/schema.mjs prints
/// them again.
export function createAuth(database: D1Database, secret: string) {
  return betterAuth({
    database,
    secret,
    baseURL: "https://api.instantcaptions.app",
    session: {
      // A device can't sign in again, so its session lasts as long as one may (400 days, the
      // most a cookie's age can be), and a day's use renews it.
      expiresIn: 60 * 60 * 24 * 400,
      updateAge: 60 * 60 * 24,
    },
    advanced: { ipAddress: { disableIpTracking: true } },
    plugins: [anonymous({ emailDomainName: "devices.instantcaptions.app" }), bearer()],
    telemetry: { enabled: false },
  });
}

export type Auth = ReturnType<typeof createAuth>;
