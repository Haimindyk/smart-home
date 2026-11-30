import { createClient } from "@/lib/supabase/client";
import { execGenericWrite } from "@/lib/supabase/generic-write";
import { classifyWriteError } from "./classify";
import { listQueuedMutations, moveToFailed, removeQueuedMutation, updateQueuedMutation, type QueuedMutation } from "./db";

/** After this many temporary failures in a row a mutation is treated as refused (it would block the queue forever). */
export const MAX_ATTEMPTS = 8;

type Write = (mutation: QueuedMutation) => Promise<{ error: { code?: string | null; message?: string | null } | null }>;

let flushing: Promise<FlushResult> | null = null;
export type FlushResult = { sent: number; failed: number; remaining: number };

/**
 * Replays queued offline mutations in order (FIFO). A temporary problem
 * (network, session, server busy) stops the flush so order is kept and the
 * rest wait for the next try; a write the server refuses is moved to the
 * failed list instead of blocking everything queued after it.
 */
export function flushMutationQueue(write?: Write): Promise<FlushResult> {
  flushing ??= runFlush(write).finally(() => {
    flushing = null;
  });
  return flushing;
}

async function runFlush(write?: Write): Promise<FlushResult> {
  const queued = (await listQueuedMutations()).sort((a, b) => (a.seq ?? 0) - (b.seq ?? 0));
  const result: FlushResult = { sent: 0, failed: 0, remaining: queued.length };
  if (queued.length === 0) return result;
  if (!write) {
    // Without a session every write would be refused and land in the failed
    // list; wait for the sign-in instead (it triggers a flush).
    const { data } = await createClient().auth.getSession();
    if (!data.session) return result;
  }
  const send: Write = write ?? ((mutation) => execGenericWrite(createClient(), mutation));

  for (const mutation of queued) {
    let error: { code?: string | null; message?: string | null } | null;
    try {
      ({ error } = await send(mutation));
    } catch (e) {
      error = { message: e instanceof Error ? e.message : String(e) };
    }
    const outcome = classifyWriteError(error);
    if (outcome === "ok" || outcome === "already_applied") {
      if (mutation.seq !== undefined) await removeQueuedMutation(mutation.seq);
      result.sent++;
      result.remaining--;
      continue;
    }
    if (outcome === "failed" || (mutation.attempts ?? 0) + 1 >= MAX_ATTEMPTS) {
      await moveToFailed(mutation, error?.code || error?.message || "failed");
      result.failed++;
      result.remaining--;
      continue;
    }
    await updateQueuedMutation({ ...mutation, attempts: (mutation.attempts ?? 0) + 1 });
    break;
  }
  return result;
}
