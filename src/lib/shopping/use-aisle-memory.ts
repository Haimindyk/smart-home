"use client";

import { useEffect, useState } from "react";
import { createClient } from "@/lib/supabase/client";
import type { AisleMemory } from "@/lib/shopping/aisles";

/** What supermarket mode learned for one shopping list (shared with the iPhone app), kept live. */
export function useAisleMemory(sectionId: string, enabled: boolean): AisleMemory | null {
  const [memory, setMemory] = useState<AisleMemory | null>(null);
  useEffect(() => {
    if (!enabled) return;
    const supabase = createClient();
    let cancelled = false;
    void supabase
      .from("shopping_aisles")
      .select("data")
      .eq("section_id", sectionId)
      .maybeSingle()
      .then(({ data }) => { if (!cancelled) setMemory((data?.data as AisleMemory | undefined) ?? null); });
    const channel = supabase
      .channel(`kh:aisles:${sectionId}:${crypto.randomUUID()}`)
      .on("postgres_changes" as never, { event: "*", schema: "public", table: "shopping_aisles", filter: `section_id=eq.${sectionId}` },
        (payload: { new?: { data?: AisleMemory } }) => setMemory(payload.new?.data ?? null))
      .subscribe();
    return () => { cancelled = true; void supabase.removeChannel(channel); };
  }, [sectionId, enabled]);
  return memory;
}
