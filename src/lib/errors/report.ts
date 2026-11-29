"use client";

import { createClient } from "@/lib/supabase/client";

const RELEASE = process.env.NEXT_PUBLIC_VERCEL_GIT_COMMIT_SHA?.slice(0, 12) ?? "local";
const recent = new Map<string, number>();
const DEDUPE_MS = 60_000;

/** Strips query strings and fragments (tokens, ids in links) from a URL before it is reported. */
export function safeUrl(href: string): string {
  try {
    const url = new URL(href);
    return `${url.origin}${url.pathname}`;
  } catch {
    return "";
  }
}

/** Normalizes anything thrown into a message and a short stack. */
export function describeError(error: unknown): { message: string; stack: string | null } {
  if (error instanceof Error) {
    return { message: `${error.name}: ${error.message}`.slice(0, 1000), stack: error.stack?.split("\n").slice(0, 15).join("\n") ?? null };
  }
  if (typeof error === "string") return { message: error.slice(0, 1000), stack: null };
  try {
    return { message: JSON.stringify(error).slice(0, 1000), stack: null };
  } catch {
    return { message: String(error).slice(0, 1000), stack: null };
  }
}

/** Sends one crash report (deduplicated for a minute). Never throws; offline or signed-out reports are dropped. */
export async function reportClientError(error: unknown): Promise<void> {
  try {
    if (typeof navigator !== "undefined" && !navigator.onLine) return;
    const { message, stack } = describeError(error);
    const now = Date.now();
    const seen = recent.get(message);
    if (seen && now - seen < DEDUPE_MS) return;
    recent.set(message, now);
    await createClient().rpc("report_client_error" as never, {
      p_message: message,
      p_stack: stack,
      p_url: typeof location === "undefined" ? null : safeUrl(location.href),
      p_release: RELEASE,
      p_user_agent: typeof navigator === "undefined" ? null : navigator.userAgent,
    } as never);
  } catch {
    // Reporting must never become a second error.
  }
}
