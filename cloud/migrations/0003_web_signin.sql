-- Signing in through the browser (the Mac download; Google anywhere): one row from the moment the
-- app opens the browser until it has its session.
create table web_signin (
  -- Goes to the provider and comes back with its answer.
  state text not null primary key,
  provider text not null,
  -- The provider puts it in the identity token, so a token can't be replayed here.
  nonce text not null,
  -- SHA-256 of a secret the app keeps, so only it can collect the session.
  challenge text not null,
  -- Once the provider has answered: the code the app collects the session with, once.
  code text unique,
  token text,
  user_id text,
  -- Unix seconds.
  expires_at integer not null
);
