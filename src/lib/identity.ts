"use client";

import { create } from "zustand";
import { persist } from "zustand/middleware";

/**
 * Who is "acting" on this device, for attribution (created_by /
 * completed_by / assignee). It is set by the PIN sign-in (IdentityGate) and
 * is NOT itself an access-control layer: the database authorizes the
 * signed-in Supabase session (is_member()), not this value.
 */
type IdentityState = {
  actingMemberId: string | null;
  setActingMemberId: (id: string | null) => void;
};

export const useIdentity = create<IdentityState>()(
  persist(
    (set) => ({
      actingMemberId: null,
      setActingMemberId: (id) => set({ actingMemberId: id }),
    }),
    { name: "kh-identity" }
  )
);
