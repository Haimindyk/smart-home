/** How a replayed (or live) write ended, from the error Supabase returned. */
export type WriteOutcome = "ok" | "already_applied" | "retry" | "failed";

type WriteError = { code?: string | null; message?: string | null; status?: number | null } | null | undefined;

const RETRYABLE_SQLSTATES = new Set(["40001", "40P01", "53300", "55P03", "57014", "57P01"]);

/**
 * - already_applied: the write's effect is already there (an insert replayed
 *   after it went through, or an update to a row deleted meanwhile).
 * - retry: the network, the session or the server had a moment; try again later.
 * - failed: the server refused the write itself (permissions, invalid data);
 *   retrying the same thing will never work.
 */
export function classifyWriteError(error: WriteError): WriteOutcome {
  if (!error) return "ok";
  const code = error.code ?? "";
  if (code === "23505" || code === "PGRST116") return "already_applied";
  if (!code) {
    // supabase-js reports a fetch that never reached the server without a code.
    if (/fetch|network|load failed|timed? ?out|abort/i.test(error.message ?? "")) return "retry";
  }
  if (code.startsWith("PGRST3")) return "retry"; // JWT expired / invalid: the session refreshes
  if (code.startsWith("08") || RETRYABLE_SQLSTATES.has(code)) return "retry";
  if (typeof error.status === "number" && (error.status >= 500 || error.status === 429 || error.status === 0)) return "retry";
  return "failed";
}
