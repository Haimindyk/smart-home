"use client";

import { useEffect, useState } from "react";
import { Copy, Link2, Loader2, Share2 } from "lucide-react";
import { toast } from "sonner";
import { createClient } from "@/lib/supabase/client";
import { useT } from "@/lib/i18n/store";
import { Button } from "@/components/ui/button";
import { Dialog, DialogContent, DialogDescription, DialogHeader, DialogTitle } from "@/components/ui/dialog";

type Link = { id: string; token: string; expires_at: string };

export function guestUrl(token: string) {
  return `${window.location.origin}/g/${token}`;
}

/** A view-only link to one list for someone outside the household; revocable, and it expires by itself. */
export function GuestLinkDialog({ sectionId, sectionName, open, onOpenChange }: { sectionId: string; sectionName: string; open: boolean; onOpenChange: (open: boolean) => void }) {
  const t = useT();
  const [days, setDays] = useState(7);
  const [links, setLinks] = useState<Link[]>([]);
  const [creating, setCreating] = useState(false);
  const [created, setCreated] = useState<string | null>(null);

  const [version, setVersion] = useState(0);
  useEffect(() => {
    if (!open) return;
    let cancelled = false;
    void createClient()
      .from("guest_links")
      .select("id,token,expires_at")
      .eq("section_id", sectionId)
      .is("revoked_at", null)
      .gt("expires_at", new Date().toISOString())
      .order("created_at", { ascending: false })
      .then(({ data }) => { if (!cancelled) setLinks(data ?? []); });
    return () => { cancelled = true; };
  }, [open, sectionId, version]);

  async function create() {
    setCreating(true);
    const { data, error } = await createClient().rpc("create_guest_link", { p_section: sectionId, p_days: days });
    setCreating(false);
    if (error || typeof data !== "string") { toast.error(t("guestLinkFailed")); return; }
    setCreated(guestUrl(data));
    setVersion((v) => v + 1);
  }

  async function share(url: string) {
    if (navigator.share) {
      try { await navigator.share({ title: sectionName, text: `״${sectionName}״ – ${t("guestViewOnly")}`, url }); return; } catch { /* closed */ }
    }
    await navigator.clipboard.writeText(url);
    toast.success(t("guestLinkCopied"));
  }

  async function revoke(link: Link) {
    const { error } = await createClient().from("guest_links").update({ revoked_at: new Date().toISOString() }).eq("id", link.id);
    if (error) { toast.error(t("guestLinkFailed")); return; }
    setLinks((l) => l.filter((x) => x.id !== link.id));
    if (created === guestUrl(link.token)) setCreated(null);
  }

  return (
    <Dialog open={open} onOpenChange={onOpenChange}>
      <DialogContent>
        <DialogHeader>
          <DialogTitle>{t("guestLink")}</DialogTitle>
          <DialogDescription>{t("guestLinkHint")}</DialogDescription>
        </DialogHeader>
        <div className="grid gap-3">
          <div role="radiogroup" aria-label={t("guestLinkValidity")} className="flex gap-2">
            {[1, 7, 30].map((d) => (
              <Button key={d} role="radio" aria-checked={days === d} variant={days === d ? "default" : "outline"} size="sm" className="flex-1" onClick={() => setDays(d)}>
                {t(d === 1 ? "guestDay" : d === 7 ? "guestWeek" : "guestMonth")}
              </Button>
            ))}
          </div>
          <Button onClick={() => void create()} disabled={creating}>
            {creating ? <Loader2 className="size-4 animate-spin" /> : <Link2 className="size-4" />} {t("guestLinkCreate")}
          </Button>
          {created && (
            <div className="flex gap-2">
              <Button variant="outline" className="flex-1" onClick={() => void share(created)}>
                <Share2 className="size-4" /> {t("guestLinkSend")}
              </Button>
              <Button variant="outline" size="icon" aria-label={t("guestLinkCopy")} onClick={() => void navigator.clipboard.writeText(created).then(() => toast.success(t("guestLinkCopied")))}>
                <Copy className="size-4" />
              </Button>
            </div>
          )}
          {links.length > 0 && (
            <div className="grid gap-1.5">
              <p className="text-xs font-semibold text-muted-foreground">{t("guestLinksActive")}</p>
              {links.map((link) => (
                <div key={link.id} className="flex items-center gap-2 rounded-lg border px-3 py-2 text-sm">
                  <span className="flex-1">
                    {t("guestLinkUntil")} {new Date(link.expires_at).toLocaleString(undefined, { day: "numeric", month: "short", hour: "2-digit", minute: "2-digit" })}
                  </span>
                  <Button variant="ghost" size="icon" className="size-7" aria-label={t("guestLinkSend")} onClick={() => void share(guestUrl(link.token))}>
                    <Share2 className="size-3.5" />
                  </Button>
                  <Button variant="ghost" size="sm" className="text-destructive" onClick={() => void revoke(link)}>
                    {t("guestLinkRevoke")}
                  </Button>
                </div>
              ))}
            </div>
          )}
        </div>
      </DialogContent>
    </Dialog>
  );
}
