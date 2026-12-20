"use client";

import { useRef, useState } from "react";
import { Loader2, ReceiptText } from "lucide-react";
import { toast } from "sonner";
import { useAppStore } from "@/lib/store/app-store";
import { useT } from "@/lib/i18n/store";
import { scanPhoto } from "@/lib/assistant/scan";
import { matchReceipt } from "@/lib/shopping/receipt";
import { Button } from "@/components/ui/button";

/** Photograph a supermarket receipt: the prices of the list's items (open, or bought in the last two weeks) follow it. */
export function ReceiptScanButton({ sectionId }: { sectionId: string }) {
  const t = useT();
  const updateTask = useAppStore((s) => s.updateTask);
  const [reading, setReading] = useState(false);
  const fileRef = useRef<HTMLInputElement>(null);

  async function read(file: File) {
    setReading(true);
    const result = await scanPhoto("receipt", file);
    setReading(false);
    if ("error" in result) { toast.error(t("renewalScanFailed")); return; }
    const since = Date.now() - 14 * 86_400_000;
    const items = Object.values(useAppStore.getState().tasks).filter(
      (x) => x.section_id === sectionId && !x.deleted_at && !x.is_note &&
        (!x.is_completed || (x.completed_at && new Date(x.completed_at).getTime() > since)),
    );
    const matches = matchReceipt(items, result.items ?? []);
    for (const m of matches) if (m.item.price !== m.price) void updateTask(m.item.id, { price: m.price, currency: "ILS" });
    if (matches.length === 0) toast(t("receiptNoMatch"));
    else toast.success(t("receiptUpdated").replace("{n}", String(matches.length)));
  }

  return (
    <>
      <Button variant="outline" className="flex-1" disabled={reading} onClick={() => fileRef.current?.click()}>
        {reading ? <Loader2 className="size-4 animate-spin" /> : <ReceiptText className="size-4" />}
        {reading ? t("receiptScanning") : t("receiptScan")}
      </Button>
      <input ref={fileRef} type="file" accept="image/*" capture="environment" hidden
        onChange={(e) => { const f = e.target.files?.[0]; e.target.value = ""; if (f) void read(f); }} />
    </>
  );
}
