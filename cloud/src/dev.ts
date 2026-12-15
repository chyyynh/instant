import { worker } from "./index";

/// For `npm run dev` only, never deployed: the Worker, taking Apple identity tokens at their
/// word, so signing in can be tried with a made-up token.
export default worker({ unverifiedAppleTokens: true });
