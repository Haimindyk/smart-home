import "fake-indexeddb/auto";
import { describe, expect, it, vi } from "vitest";

vi.mock("@/lib/supabase/client", () => ({ createClient: () => ({}) }));

import { classifyWriteError } from "@/lib/offline/classify";
import { enqueueMutation, listFailedMutations, listQueuedMutations, requeueFailedMutation, syncCounts, type QueuedMutation } from "@/lib/offline/db";
import { flushMutationQueue, MAX_ATTEMPTS } from "@/lib/offline/queue";

const queue = async (title: string) =>
  enqueueMutation({ table: "tasks", op: "insert", payload: { title }, createdAt: new Date().toISOString() });
const titles = (rows: QueuedMutation[]) => rows.map((m) => m.payload.title);

describe("classifying write errors", () => {
  it("separates temporary problems from refusals", () => {
    expect(classifyWriteError(null)).toBe("ok");
    expect(classifyWriteError({ code: "23505", message: "duplicate key" })).toBe("already_applied");
    expect(classifyWriteError({ code: "PGRST116" })).toBe("already_applied");
    expect(classifyWriteError({ message: "TypeError: Failed to fetch" })).toBe("retry");
    expect(classifyWriteError({ code: "PGRST301", message: "JWT expired" })).toBe("retry");
    expect(classifyWriteError({ code: "57014" })).toBe("retry");
    expect(classifyWriteError({ code: "42501", message: "new row violates row-level security policy" })).toBe("failed");
    expect(classifyWriteError({ code: "22P02", message: "invalid input syntax" })).toBe("failed");
  });
});

describe("offline queue replay", () => {
  it("keeps order on a temporary error, sets a refused write aside, and drops writes already applied", async () => {
    await queue("a");
    await queue("refused");
    await queue("duplicate");
    await queue("b");

    let networkDown = true;
    const write = vi.fn(async (m: QueuedMutation) => {
      if (networkDown) return { error: { message: "Failed to fetch" } };
      if (m.payload.title === "refused") return { error: { code: "42501", message: "rls" } };
      if (m.payload.title === "duplicate") return { error: { code: "23505", message: "dup" } };
      return { error: null };
    });

    expect(await flushMutationQueue(write)).toEqual({ sent: 0, failed: 0, remaining: 4 });
    expect(write).toHaveBeenCalledTimes(1);
    expect((await listQueuedMutations())[0].attempts).toBe(1);

    networkDown = false;
    expect(await flushMutationQueue(write)).toEqual({ sent: 3, failed: 1, remaining: 0 });
    expect(titles(await listQueuedMutations())).toEqual([]);
    const failed = await listFailedMutations();
    expect(titles(failed)).toEqual(["refused"]);
    expect(failed[0].failure).toBe("42501");
    expect(await syncCounts()).toEqual({ pending: 0, failed: 1 });

    await requeueFailedMutation(failed[0].seq!);
    expect(await syncCounts()).toEqual({ pending: 1, failed: 0 });
    await flushMutationQueue(async () => ({ error: null }));
    expect(await syncCounts()).toEqual({ pending: 0, failed: 0 });
  });

  it("stops retrying a write that keeps failing temporarily", async () => {
    await queue("stuck");
    await queue("after");
    const down = async () => ({ error: { message: "Failed to fetch" } });
    for (let i = 0; i < MAX_ATTEMPTS - 1; i++) await flushMutationQueue(down);
    expect(await syncCounts()).toEqual({ pending: 2, failed: 0 });
    await flushMutationQueue(down);
    expect(titles(await listFailedMutations())).toContain("stuck");
    await flushMutationQueue(async () => ({ error: null }));
    expect(await syncCounts()).toEqual({ pending: 0, failed: 1 });
  });

  it("never runs two replays at once", async () => {
    await queue("once");
    let calls = 0;
    const slow = async () => {
      calls++;
      await new Promise((r) => setTimeout(r, 10));
      return { error: null };
    };
    await Promise.all([flushMutationQueue(slow), flushMutationQueue(slow)]);
    expect(calls).toBe(1);
  });
});
