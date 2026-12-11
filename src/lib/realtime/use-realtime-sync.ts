"use client";

import { useEffect } from "react";
import {
  REALTIME_SUBSCRIBE_STATES,
  type RealtimeChannel,
} from "@supabase/supabase-js";
import { createClient } from "@/lib/supabase/client";
import { useAppStore } from "@/lib/store/app-store";
import { loadSnapshot, saveSnapshot } from "@/lib/offline/db";
import { flushMutationQueue } from "@/lib/offline/queue";
import type {
  Member,
  Section,
  Task,
  Chore,
  ChoreCompletion,
  Attachment,
  ActivityLog,
  FamilyEvent,
  AiSuggestion,
  AiPrivateMessage,
} from "@/types/domain";

/** Delay before rejoining the realtime channel after an error/timeout/close, to avoid retry storms. */
const REJOIN_DELAY_MS = 2000;

type Snapshot = {
  members: Member[];
  sections: Section[];
  tasks: Task[];
  chores: Chore[];
  choreCompletions: ChoreCompletion[];
  attachments: Attachment[];
  activityLog: ActivityLog[];
  familyEvents: FamilyEvent[];
  aiSuggestions: AiSuggestion[];
  aiPrivateMessages: AiPrivateMessage[];
};

const TABLES = [
  "members",
  "sections",
  "tasks",
  "chores",
  "chore_completions",
  "attachments",
  "activity_log",
  "family_events",
  "ai_suggestions",
  "ai_private_messages",
] as const;

async function fetchAll(): Promise<Snapshot> {
  const supabase = createClient();
  const [
    members,
    sections,
    tasks,
    chores,
    choreCompletions,
    attachments,
    activityLog,
    familyEvents,
    aiSuggestions,
    aiPrivateMessages,
  ] = await Promise.all([
    supabase
      .from("members")
      .select(
        "id,email,user_id,display_name,avatar_emoji,color,locale,created_at,updated_at,avatar_photo_url,is_ai_companion_target,last_chat_at,gender",
      ),
    supabase.from("sections").select("*").order("position"),
    supabase.from("tasks").select("*").order("position"),
    supabase.from("chores").select("*").order("position"),
    supabase.from("chore_completions").select("*"),
    supabase.from("attachments").select("*"),
    supabase
      .from("activity_log")
      .select("*")
      .order("seq", { ascending: false })
      .limit(200),
    supabase.from("family_events").select("*").order("event_date"),
    supabase
      .from("ai_suggestions")
      .select("*")
      .eq("status", "open")
      .order("created_at", { ascending: false }),
    // Fetches every member's private messages, not just the current
    // device's acting member — the same soft, UX-level privacy as the rest
    // of this app (see migration 0026): the UI only ever *displays* a
    // member their own rows (personal-note-card.tsx), it isn't enforced
    // here or by RLS.
    supabase
      .from("ai_private_messages")
      .select("*")
      .order("created_at", { ascending: false }),
  ]);
  // A failed read must not look like an empty household: that would replace
  // the store and the offline snapshot with nothing (for example while the
  // session is being restored, when the server answers "permission denied").
  const failed = [members, sections, tasks, chores, choreCompletions, attachments, activityLog, familyEvents, aiSuggestions, aiPrivateMessages].find(
    (result) => result.error,
  );
  if (failed?.error) throw failed.error;
  return {
    members: (members.data ?? []) as Member[],
    sections: (sections.data ?? []) as Section[],
    tasks: (tasks.data ?? []) as Task[],
    chores: (chores.data ?? []) as Chore[],
    choreCompletions: (choreCompletions.data ?? []) as ChoreCompletion[],
    attachments: (attachments.data ?? []) as Attachment[],
    activityLog: (activityLog.data ?? []) as ActivityLog[],
    familyEvents: (familyEvents.data ?? []) as FamilyEvent[],
    aiSuggestions: (aiSuggestions.data ?? []) as AiSuggestion[],
    aiPrivateMessages: (aiPrivateMessages.data ?? []) as AiPrivateMessage[],
  };
}

/**
 * Boots the app's data layer once at the root:
 * 1. Instant paint from the last IndexedDB snapshot (works fully offline).
 * 2. Fresh fetch from Supabase to reconcile (small dataset — refetch-all is
 *    simpler and just as fast as a delta query at this scale).
 * 3. A single realtime channel that keeps every table live from then on.
 * 4. Reconnect handling: flush queued offline writes, then refetch once.
 */
export function useRealtimeSync() {
  const hydrate = useAppStore((s) => s.hydrate);
  const applyRemote = useAppStore((s) => s.applyRemote);

  useEffect(() => {
    let cancelled = false;
    let channel: RealtimeChannel | null = null;
    let rejoinTimer: ReturnType<typeof setTimeout> | null = null;

    const supabase = createClient();

    // Fetches everything fresh and reconciles the store — this is the one
    // resync path used on first boot, on reconnect (online), on channel
    // re-subscribe, and on tab foreground (visibilitychange).
    const resync = async () => {
      try {
        // Household data is readable by signed-in members only; before the
        // PIN sign-in there is nothing to fetch (the cached snapshot stands).
        const { data } = await supabase.auth.getSession();
        if (!data.session) return;
        const fresh = await fetchAll();
        if (cancelled) return;
        hydrate(fresh);
        void saveSnapshot(fresh);
      } catch {
        // Offline / transient failure: cached or current state stands until next resync.
      }
    };

    const clearRejoinTimer = () => {
      if (rejoinTimer !== null) {
        clearTimeout(rejoinTimer);
        rejoinTimer = null;
      }
    };

    // Builds and subscribes the single "kh:db" channel. On drop
    // (error/timeout/close) it tears itself down and schedules a rejoin
    // after a short delay, so a backgrounded/slept device self-heals instead
    // of going stale until a manual reload.
    const connect = () => {
      // A fresh topic per connection: supabase.channel() hands back an existing channel with the same topic, and the
      // previous one may not be removed yet (removeChannel is async). Adding listeners to that already-subscribed
      // channel threw "cannot add postgres_changes callbacks ... after subscribe()" and left the page without live updates.
      const ch = supabase.channel(`kh:db:${crypto.randomUUID()}`);
      for (const table of TABLES) {
        ch.on(
          "postgres_changes" as never,
          { event: "*", schema: "public", table },
          (payload: {
            eventType: "INSERT" | "UPDATE" | "DELETE";
            new: Record<string, unknown>;
            old: Record<string, unknown>;
          }) => {
            applyRemote(
              table,
              payload.eventType,
              payload.new ?? null,
              payload.old ?? null,
            );
          },
        );
      }
      channel = ch;
      ch.subscribe((status) => {
        if (cancelled) return;
        if (status === REALTIME_SUBSCRIBE_STATES.SUBSCRIBED) {
          // Catches anything missed while (re)connecting.
          void resync();
        } else if (
          status === REALTIME_SUBSCRIBE_STATES.CHANNEL_ERROR ||
          status === REALTIME_SUBSCRIBE_STATES.TIMED_OUT ||
          status === REALTIME_SUBSCRIBE_STATES.CLOSED
        ) {
          if (rejoinTimer !== null) return; // a rejoin is already scheduled
          rejoinTimer = setTimeout(() => {
            rejoinTimer = null;
            if (cancelled) return;
            supabase.removeChannel(ch);
            if (channel === ch) channel = null;
            connect();
          }, REJOIN_DELAY_MS);
        }
      });
    };

    (async () => {
      const cached = await loadSnapshot<Snapshot>();
      if (cached && !cancelled) hydrate(cached);
      // Changes queued in an earlier visit (the app was closed while offline)
      // go out before the fresh read, so the read already includes them.
      if (navigator.onLine) await flushMutationQueue();
      await resync();
    })();

    connect();

    const handleOnline = async () => {
      await flushMutationQueue();
      await resync();
    };
    window.addEventListener("online", handleOnline);

    // Right after the PIN sign-in (or a session restored on another tab),
    // deliver anything queued and load the household.
    const {
      data: { subscription: authSubscription },
    } = supabase.auth.onAuthStateChange((event) => {
      if (event === "SIGNED_IN") void handleOnline();
    });

    const handleVisibilityChange = () => {
      if (document.visibilityState === "visible")
        void (navigator.onLine ? flushMutationQueue() : Promise.resolve()).then(resync);
    };
    document.addEventListener("visibilitychange", handleVisibilityChange);

    // Keep the offline snapshot fresh so a later cold start (no network yet) has data.
    const unsubscribeSnapshot = useAppStore.subscribe((state) => {
      void saveSnapshot({
        members: Object.values(state.members),
        sections: Object.values(state.sections),
        tasks: Object.values(state.tasks),
        chores: Object.values(state.chores),
        choreCompletions: Object.values(state.choreCompletions),
        attachments: Object.values(state.attachments),
        // Cap what's persisted to the newest ~200 (matches the initial fetch limit)
        // so a cold start's IndexedDB payload stays bounded.
        activityLog: Object.values(state.activityLog)
          .sort((a, b) => b.seq - a.seq)
          .slice(0, 200),
        familyEvents: Object.values(state.familyEvents),
        aiSuggestions: Object.values(state.aiSuggestions),
        aiPrivateMessages: Object.values(state.aiPrivateMessages),
      });
    });

    return () => {
      cancelled = true;
      clearRejoinTimer();
      window.removeEventListener("online", handleOnline);
      authSubscription.unsubscribe();
      document.removeEventListener("visibilitychange", handleVisibilityChange);
      unsubscribeSnapshot();
      if (channel) supabase.removeChannel(channel);
    };
  }, [hydrate, applyRemote]);
}
