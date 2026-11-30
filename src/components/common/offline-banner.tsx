"use client";

import { useState } from "react";
import { CloudUpload, TriangleAlert, WifiOff } from "lucide-react";
import { useT } from "@/lib/i18n/store";
import { useSyncStatus } from "@/lib/offline/use-sync-status";
import { discardFailedMutation, listFailedMutations, requeueFailedMutation, type QueuedMutation } from "@/lib/offline/db";
import { flushMutationQueue } from "@/lib/offline/queue";
import { Button } from "@/components/ui/button";
import { Dialog, DialogContent, DialogDescription, DialogHeader, DialogTitle } from "@/components/ui/dialog";

/** Connection and sync state: offline (with how much is waiting), sending, or changes the server refused. */
export function OfflineBanner() {
  const t = useT();
  const { online, pending, failed } = useSyncStatus();
  const [open, setOpen] = useState(false);
  const [rows, setRows] = useState<QueuedMutation[]>([]);

  async function showFailed() {
    setRows(await listFailedMutations());
    setOpen(true);
  }
  async function retry(seq: number) {
    await requeueFailedMutation(seq);
    setRows(await listFailedMutations());
    if (online) void flushMutationQueue();
  }
  async function discard(seq: number) {
    await discardFailedMutation(seq);
    setRows(await listFailedMutations());
  }

  return (
    <>
      {!online ? (
        <div className="flex items-center justify-center gap-2 bg-amber-500/90 py-1.5 text-xs font-medium text-amber-950" role="status">
          <WifiOff className="size-3.5" />
          {t("offline")}
          {pending > 0 && <span>· {pending} {t("syncPending")}</span>}
        </div>
      ) : pending > 0 ? (
        <div className="flex items-center justify-center gap-2 bg-sky-500/15 py-1 text-xs font-medium text-sky-700 dark:text-sky-300" role="status">
          <CloudUpload className="size-3.5" /> {t("syncSending")} ({pending})
        </div>
      ) : null}
      {failed > 0 && (
        <div className="flex items-center justify-center gap-2 bg-destructive/10 py-1 text-xs font-medium text-destructive" role="alert">
          <TriangleAlert className="size-3.5" /> {failed} {t("syncFailed")}
          <button className="underline underline-offset-2" onClick={() => void showFailed()}>
            {t("syncDetails")}
          </button>
        </div>
      )}
      <Dialog open={open} onOpenChange={setOpen}>
        <DialogContent className="max-h-[80vh] overflow-y-auto sm:max-w-md">
          <DialogHeader>
            <DialogTitle>{t("syncFailedTitle")}</DialogTitle>
            <DialogDescription>{t("syncFailedHint")}</DialogDescription>
          </DialogHeader>
          <ul className="flex flex-col gap-2">
            {rows.map((row) => (
              <li key={row.seq} className="flex items-center gap-2 rounded-lg border p-2 text-sm">
                <div className="min-w-0 flex-1">
                  <p dir="auto" className="truncate font-medium">
                    {String(row.payload.title ?? row.payload.name ?? row.payload.display_name ?? row.rpcName ?? row.table)}
                  </p>
                  <p className="text-xs text-muted-foreground" dir="ltr">
                    {row.table} · {row.op} · {new Date(row.createdAt).toLocaleString()} · {row.failure}
                  </p>
                </div>
                <Button size="sm" variant="outline" onClick={() => void retry(row.seq!)}>
                  {t("syncRetry")}
                </Button>
                <Button size="sm" variant="ghost" onClick={() => void discard(row.seq!)}>
                  {t("syncDiscard")}
                </Button>
              </li>
            ))}
          </ul>
        </DialogContent>
      </Dialog>
    </>
  );
}
