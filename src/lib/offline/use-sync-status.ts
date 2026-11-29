"use client";

import { useEffect, useState, useSyncExternalStore } from "react";
import { SYNC_CHANGED_EVENT, syncCounts } from "./db";

function subscribeOnline(callback: () => void) {
  window.addEventListener("online", callback);
  window.addEventListener("offline", callback);
  return () => {
    window.removeEventListener("online", callback);
    window.removeEventListener("offline", callback);
  };
}

/** Connectivity plus how many offline changes are waiting or were refused. */
export function useSyncStatus() {
  const online = useSyncExternalStore(subscribeOnline, () => navigator.onLine, () => true);
  const [counts, setCounts] = useState({ pending: 0, failed: 0 });
  useEffect(() => {
    let cancelled = false;
    const refresh = () =>
      void syncCounts()
        .then((next) => {
          if (!cancelled) setCounts(next);
        })
        .catch(() => {});
    refresh();
    window.addEventListener(SYNC_CHANGED_EVENT, refresh);
    window.addEventListener("online", refresh);
    return () => {
      cancelled = true;
      window.removeEventListener(SYNC_CHANGED_EVENT, refresh);
      window.removeEventListener("online", refresh);
    };
  }, []);
  return { online, ...counts };
}
