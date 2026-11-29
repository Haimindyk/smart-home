import { PGlite } from "@electric-sql/pglite";
import { readFileSync } from "node:fs";
import { afterAll, beforeAll, describe, expect, it } from "vitest";

let db: PGlite;
const count = async () => (await db.query<{ n: number }>("select count(*)::int n from public.activity_log")).rows[0].n;

beforeAll(async () => {
  db = new PGlite();
  await db.exec(`
    create table public.activity_log(id uuid primary key default gen_random_uuid(), seq bigserial, action text,
      created_at timestamptz not null default now());
    create function public.trim_activity_log() returns trigger language plpgsql as $$ begin
      delete from public.activity_log where seq <= (select seq from public.activity_log order by seq desc offset 30 limit 1);
      return null; end; $$;
    create trigger activity_log_trim after insert on public.activity_log for each row execute function public.trim_activity_log();
  `);
  await db.exec(readFileSync(new URL("../../supabase/migrations/20261130110000_activity_log_retention.sql", import.meta.url), "utf8"));
});

afterAll(async () => {
  await db.close();
});

describe("activity log retention", () => {
  it("keeps every entry from the last 90 days", async () => {
    await db.exec("insert into public.activity_log(action) select 'created' from generate_series(1, 300)");
    expect(await count()).toBe(300);
  });

  it("drops old entries beyond the newest 200", async () => {
    await db.exec("update public.activity_log set created_at = now() - interval '120 days'");
    await db.exec("insert into public.activity_log(action) values ('completed')");
    expect(await count()).toBe(200);
    const [{ action }] = (await db.query<{ action: string }>("select action from public.activity_log order by seq desc limit 1")).rows;
    expect(action).toBe("completed");
  });
});
