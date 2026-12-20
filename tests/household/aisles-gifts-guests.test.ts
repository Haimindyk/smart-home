import { beforeAll, describe, expect, it } from "vitest";
import { as, boardSection, db, householdSection, memberA, memberB, setupHousehold, userA, userB } from "./schema";

beforeAll(async () => {
  await setupHousehold([]);
  await db.exec(`
    alter table public.sections add column kind text default 'shopping', add column emoji text;
    alter table public.tasks add column position text default 'a', add column quantity numeric, add column unit text,
      add column completed_at timestamptz, add column parent_task_id uuid;
  `);
  await db.exec((await import("node:fs")).readFileSync(new URL("../../supabase/migrations/20261221090000_shared_aisles_gifts_guest_links.sql", import.meta.url), "utf8"));
});

describe("shared supermarket aisles", () => {
  it("is shared by whoever can see the list, and private lists stay private", async () => {
    await as("authenticated", userA, `insert into public.shopping_aisles(section_id, data) values ('${householdSection}', '{"overrides":{"חלב":"dairy"}}')`);
    const seen = await as("authenticated", userB, `select data->'overrides'->>'חלב' as aisle from public.shopping_aisles`);
    expect(seen).toEqual([{ aisle: "dairy" }]);
    await expect(as("authenticated", userB, `insert into public.shopping_aisles(section_id) values ('${boardSection}')`)).rejects.toThrow();
  });
});

describe("gift ideas", () => {
  it("are hidden from the member they are for", async () => {
    await as("authenticated", userA, `insert into public.gift_ideas(for_member_id, title) values ('${memberB}', 'אוזניות')`);
    expect((await as("authenticated", userA, `select title from public.gift_ideas`))).toHaveLength(1);
    expect((await as("authenticated", userB, `select title from public.gift_ideas`))).toHaveLength(0);
    await expect(as("authenticated", userB, `insert into public.gift_ideas(for_member_id, title) values ('${memberB}', 'for me')`)).rejects.toThrow();
    await as("authenticated", userB, `insert into public.gift_ideas(for_member_id, title) values ('${memberA}', 'ספר')`);
    expect((await as("authenticated", userA, `select title from public.gift_ideas order by title`))).toEqual([{ title: "אוזניות" }]);
  });
});

describe("guest links", () => {
  it("show one list, read-only, until revoked", async () => {
    const made = await as("authenticated", userA, `select public.create_guest_link('${householdSection}', 7) as token`);
    const token = (made[0] as { token: string }).token;
    expect(token).toMatch(/^[0-9a-f]{64}$/);
    const list = await as("anon", null, `select public.guest_list('${token}') as list`);
    const body = (list[0] as { list: { name: string; items: { title: string }[] } }).list;
    expect(body.name).toBe("Home");
    expect(body.items.map((i) => i.title)).toEqual(["milk"]);
    await expect(as("authenticated", userB, `select public.create_guest_link('${boardSection}', 7)`)).rejects.toThrow();
    await as("authenticated", userB, `update public.guest_links set revoked_at = now() where token = '${token}'`);
    expect((await as("anon", null, `select public.guest_list('${token}') as list`))[0]).toEqual({ list: null });
    expect((await as("anon", null, `select public.guest_list('nope') as list`))[0]).toEqual({ list: null });
  });
});
