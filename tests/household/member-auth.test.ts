import { afterAll, beforeAll, describe, expect, it } from "vitest";
import { as, db, memberA, memberB, setupHousehold, stranger, userA, userB } from "./schema";

beforeAll(async () => {
  await setupHousehold(["20261130090000_household_member_auth.sql"]);
});

afterAll(async () => {
  await db.close();
});

describe("household member authorization", () => {
  it("gives the public key no access to household tables", async () => {
    await expect(as("anon", null, "select * from public.tasks")).rejects.toThrow(/permission denied/);
    await expect(as("anon", null, "select * from public.members")).rejects.toThrow(/permission denied/);
    await expect(
      as("anon", null, "update public.members set email = 'x@evil' where id = $1", [memberA]),
    ).rejects.toThrow(/permission denied/);
  });

  it("shows nothing to a signed-in user who is not a household member", async () => {
    expect(await as("authenticated", stranger, "select * from public.tasks")).toHaveLength(0);
    expect(await as("authenticated", stranger, "select * from public.members")).toHaveLength(0);
    expect(await as("authenticated", stranger, "select * from public.family_events")).toHaveLength(0);
  });

  it("keeps household and board visibility for members", async () => {
    const forA = await as<{ title: string }>("authenticated", userA, "select title from public.tasks order by title");
    expect(forA.map((r) => r.title)).toEqual(["milk", "secret gift"]);
    const forB = await as<{ title: string }>("authenticated", userB, "select title from public.tasks");
    expect(forB.map((r) => r.title)).toEqual(["milk"]);
  });

  it("lets members edit profiles but not sign-in linkage, and not add members directly", async () => {
    await as("authenticated", userA, "update public.members set display_name = 'B2' where id = $1", [memberB]);
    const [b] = await as<{ display_name: string }>("service_role", null, "select display_name from public.members where id = $1", [memberB]);
    expect(b.display_name).toBe("B2");
    await expect(
      as("authenticated", userA, "update public.members set email = 'x@evil' where id = $1", [memberB]),
    ).rejects.toThrow(/permission denied/);
    await expect(
      as("authenticated", userA, "update public.members set user_id = $2 where id = $1", [memberB, userA]),
    ).rejects.toThrow(/permission denied/);
    await expect(
      as("authenticated", userA, "insert into public.members(id, display_name) values (gen_random_uuid(), 'new')"),
    ).rejects.toThrow(/permission denied/);
  });

  it("drops the plaintext PIN column", async () => {
    const cols = await as<{ column_name: string }>(
      "service_role",
      null,
      "select column_name from information_schema.columns where table_name = 'members' and column_name = 'pin'",
    );
    expect(cols).toHaveLength(0);
  });

  it("shows each member only their own private messages", async () => {
    const rows = await as<{ body: string }>("authenticated", userB, "select body from public.ai_private_messages");
    expect(rows.map((r) => r.body)).toEqual(["for B"]);
  });

  it("keeps AI counters and push secrets server-only", async () => {
    await expect(as("authenticated", userA, "select public.increment_ai_usage()")).rejects.toThrow(/permission denied/);
    await expect(as("anon", null, "select public.get_push_config('x')")).rejects.toThrow(/permission denied/);
    await expect(as("authenticated", userA, "select * from public.ai_usage")).rejects.toThrow(/permission denied/);
    await expect(
      as("authenticated", userA, "select public.increment_ai_member_usage($1)", [memberA]),
    ).rejects.toThrow(/permission denied/);
    const first = await as<{ n: number }>("service_role", null, "select public.increment_ai_member_usage($1) n", [memberA]);
    const second = await as<{ n: number }>("service_role", null, "select public.increment_ai_member_usage($1) n", [memberA]);
    const other = await as<{ n: number }>("service_role", null, "select public.increment_ai_member_usage($1) n", [memberB]);
    expect([first[0].n, second[0].n, other[0].n]).toEqual([1, 2, 1]);
  });

  it("issues private, rotatable calendar links scoped to what the member can see", async () => {
    await expect(as("anon", null, "select public.my_calendar_feed_token()")).rejects.toThrow(/permission denied/);
    await expect(as("authenticated", stranger, "select public.my_calendar_feed_token()")).rejects.toThrow(/unauthorized/);

    const [{ t: tokenB }] = await as<{ t: string }>("authenticated", userB, "select public.my_calendar_feed_token() t");
    const [{ t: again }] = await as<{ t: string }>("authenticated", userB, "select public.my_calendar_feed_token() t");
    expect(tokenB).toMatch(/^[0-9a-f]{64}$/);
    expect(again).toBe(tokenB);

    await expect(
      as("authenticated", userB, "select public.calendar_feed_items($1)", [tokenB]),
    ).rejects.toThrow(/permission denied/);

    type Feed = { f: { events: { title: string }[]; tasks: { title: string }[] } | null };
    const [{ f: feedB }] = await as<Feed>("service_role", null, "select public.calendar_feed_items($1) f", [tokenB]);
    expect(feedB?.events.map((e) => e.title)).toEqual(["birthday"]);
    expect(feedB?.tasks.map((t) => t.title)).toEqual(["milk"]);

    const [{ t: tokenA }] = await as<{ t: string }>("authenticated", userA, "select public.my_calendar_feed_token() t");
    const [{ f: feedA }] = await as<Feed>("service_role", null, "select public.calendar_feed_items($1) f", [tokenA]);
    expect(feedA?.tasks.map((t) => t.title).sort()).toEqual(["milk", "secret gift"]);

    const [{ t: rotated }] = await as<{ t: string }>("authenticated", userB, "select public.my_calendar_feed_token(true) t");
    expect(rotated).not.toBe(tokenB);
    const [{ f: stale }] = await as<Feed>("service_role", null, "select public.calendar_feed_items($1) f", [tokenB]);
    expect(stale).toBeNull();
    const [{ f: unknown }] = await as<Feed>("service_role", null, "select public.calendar_feed_items($1) f", ["0".repeat(64)]);
    expect(unknown).toBeNull();
  });
});
