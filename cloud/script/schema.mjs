// Prints the SQL for Better Auth's tables, for a new migration when its plugins or version change:
//   node script/schema.mjs > migrations/000N_auth.sql
import { DatabaseSync } from "node:sqlite";
import { getMigrations } from "better-auth/db/migration";
import { anonymous } from "better-auth/plugins/anonymous";
import { bearer } from "better-auth/plugins/bearer";

const { compileMigrations } = await getMigrations({
  database: new DatabaseSync(":memory:"),
  secret: "x".repeat(32),
  plugins: [anonymous(), bearer()],
});
console.log(await compileMigrations());
