import { afterAll, beforeAll, describe, expect, it } from "vitest";
import { as, db, setupHousehold, stranger, userA, userB } from "./schema";

beforeAll(async () => {
  await setupHousehold(["20261130090000_household_member_auth.sql", "20261202090000_personal_sections.sql"]);
});

afterAll(async () => {
  await db.close();
});

describe("personal categories", () => {
  it("gives each member one personal board, created on first use", async () => {
    const [{ b: first }] = await as<{ b: string }>("authenticated", userA, "select public.my_personal_board() b");
    const [{ b: again }] = await as<{ b: string }>("authenticated", userA, "select public.my_personal_board() b");
    const [{ b: other }] = await as<{ b: string }>("authenticated", userB, "select public.my_personal_board() b");
    expect(again).toBe(first);
    expect(other).not.toBe(first);
    await expect(as("authenticated", stranger, "select public.my_personal_board()")).rejects.toThrow(/unauthorized/);
    await expect(as("anon", null, "select public.my_personal_board()")).rejects.toThrow(/permission denied/);
  });

  it("shows a personal section and its tasks to its owner only", async () => {
    const [{ b }] = await as<{ b: string }>("authenticated", userA, "select public.my_personal_board() b");
    await as("authenticated", userA, "insert into public.sections(id, name, board_id) values ('5e000000-0000-4000-8000-0000000000aa', 'mine', $1)", [b]);
    await as("authenticated", userA, "insert into public.tasks(section_id, title) values ('5e000000-0000-4000-8000-0000000000aa', 'private thing')");
    expect(await as("authenticated", userA, "select * from public.sections where name = 'mine'")).toHaveLength(1);
    expect(await as("authenticated", userB, "select * from public.sections where name = 'mine'")).toHaveLength(0);
    expect(await as("authenticated", userB, "select * from public.tasks where title = 'private thing'")).toHaveLength(0);
    await expect(
      as("authenticated", userB, "insert into public.sections(id, name, board_id) values (gen_random_uuid(), 'sneaky', $1)", [b]),
    ).rejects.toThrow(/row-level security/);
  });
});
