-- What an account may use: set by redeeming a code (later, by a purchase).
create table entitlement (
  user_id text not null primary key references "user" ("id") on delete cascade,
  plan text not null,
  -- Cloud speech a calendar month (UTC), in seconds.
  monthly_seconds integer not null,
  -- Unix seconds; null never ends.
  expires_at integer,
  source text not null,
  updated_at integer not null
);

-- Codes that grant a plan. Made with script/new-code.sh.
create table code (
  code text not null primary key,
  plan text not null default 'pro',
  monthly_seconds integer not null,
  -- How long the plan lasts from redeeming; null never ends.
  days integer,
  -- One per device: a person's Mac and iPhone are two accounts.
  max_uses integer not null default 1,
  uses integer not null default 0,
  note text,
  created_at integer not null
);

create table redemption (
  code text not null references code (code),
  user_id text not null references "user" ("id") on delete cascade,
  redeemed_at integer not null,
  primary key (code, user_id)
);

-- Soniox's usage logs, one row a finished stream, by the account its key was issued to.
create table usage_log (
  uuid text not null primary key,
  user_id text not null,
  -- Unix seconds.
  ended_at integer not null,
  audio_ms integer not null
);
create index usage_log_user_idx on usage_log (user_id, ended_at);

-- How far the usage logs have been read (one row).
create table usage_sync (
  id integer not null primary key check (id = 1),
  -- ISO 8601, the latest end_time read.
  through text,
  -- Unix seconds, when they were last read.
  at integer not null default 0
);
insert into usage_sync (id) values (1);
