"use client";

import { useCallback, useEffect, useMemo, useState } from "react";
import { EyeOff, ExternalLink, Plus, Trash2 } from "lucide-react";
import { toast } from "sonner";
import { createClient } from "@/lib/supabase/client";
import { useAppStore } from "@/lib/store/app-store";
import { useIdentity } from "@/lib/identity";
import { useT } from "@/lib/i18n/store";
import { Button } from "@/components/ui/button";
import { Input } from "@/components/ui/input";
import { Dialog, DialogContent, DialogDescription, DialogHeader, DialogTitle } from "@/components/ui/dialog";
import type { Tables } from "@/types/database";
import type { FamilyEvent } from "@/types/domain";

type Gift = Tables<"gift_ideas">;

/**
 * Gift ideas everyone in the household sees except the person they are for (the database never returns those rows
 * to them). "I'll buy it" marks an idea so nobody buys it twice.
 */
export function GiftsDialog({ open, onOpenChange, event }: { open: boolean; onOpenChange: (open: boolean) => void; event?: FamilyEvent | null }) {
  const t = useT();
  const members = useAppStore((s) => s.members);
  const me = useIdentity((s) => s.actingMemberId);
  const [gifts, setGifts] = useState<Gift[]>([]);
  const [title, setTitle] = useState("");
  const [price, setPrice] = useState("");
  const [url, setUrl] = useState("");
  const [forMember, setForMember] = useState("");
  const [saving, setSaving] = useState(false);

  const birthdayMember = event?.participant_ids?.[0] ?? null;
  const isMine = !!birthdayMember && birthdayMember === me;

  // Bumped to read the list again (after a change from another device).
  const [version, setVersion] = useState(0);
  useEffect(() => {
    if (!open) return;
    let cancelled = false;
    void createClient()
      .from("gift_ideas")
      .select("*")
      .order("created_at", { ascending: true })
      .then(({ data }) => { if (!cancelled) setGifts(data ?? []); });
    return () => { cancelled = true; };
  }, [open, version]);
  useEffect(() => {
    if (!open) return;
    const supabase = createClient();
    const channel = supabase
      .channel(`kh:gifts:${crypto.randomUUID()}`)
      .on("postgres_changes", { event: "*", schema: "public", table: "gift_ideas" }, () => setVersion((v) => v + 1))
      .subscribe();
    return () => { void supabase.removeChannel(channel); };
  }, [open]);

  const shown = useMemo(
    () => (event ? gifts.filter((g) => g.event_id === event.id || (!g.event_id && !!birthdayMember && g.for_member_id === birthdayMember)) : gifts),
    [gifts, event, birthdayMember],
  );
  const nameOf = useCallback((g: Gift) => (g.for_member_id ? members[g.for_member_id]?.display_name : null) ?? g.for_name ?? "—", [members]);
  const groups = useMemo(() => {
    const map = new Map<string, Gift[]>();
    for (const g of shown) map.set(nameOf(g), [...(map.get(nameOf(g)) ?? []), g]);
    return [...map.entries()];
  }, [shown, nameOf]);

  async function add() {
    const text = title.trim();
    const member = event ? birthdayMember : forMember || null;
    if (!text || (!event && !member)) return;
    setSaving(true);
    const amount = Number(price.replace(",", "."));
    const { data, error } = await createClient()
      .from("gift_ideas")
      .insert({
        title: text,
        for_member_id: member,
        for_name: member ? null : event?.title ?? null,
        event_id: event?.id ?? null,
        price: price && Number.isFinite(amount) ? amount : null,
        url: url.trim() || null,
      })
      .select()
      .single();
    setSaving(false);
    if (error || !data) { toast.error(t("giftFailed")); return; }
    setGifts((g) => [...g.filter((x) => x.id !== data.id), data]);
    setTitle(""); setPrice(""); setUrl("");
  }

  async function setTaken(g: Gift, taken: boolean) {
    const prev = gifts;
    setGifts((all) => all.map((x) => (x.id === g.id ? { ...x, taken_by: taken ? me : null } : x)));
    const { error } = await createClient().from("gift_ideas").update({ taken_by: taken ? me : null }).eq("id", g.id);
    if (error) { setGifts(prev); toast.error(t("giftFailed")); }
  }

  async function remove(g: Gift) {
    const prev = gifts;
    setGifts((all) => all.filter((x) => x.id !== g.id));
    const { error } = await createClient().from("gift_ideas").delete().eq("id", g.id);
    if (error) { setGifts(prev); toast.error(t("giftFailed")); }
  }

  return (
    <Dialog open={open} onOpenChange={onOpenChange}>
      <DialogContent className="max-h-[85dvh] overflow-y-auto">
        <DialogHeader>
          <DialogTitle>{event ? `${t("gifts")} · ${event.title}` : t("gifts")}</DialogTitle>
          <DialogDescription>{t("giftsHint")}</DialogDescription>
        </DialogHeader>
        {isMine ? (
          <p className="flex items-center gap-2 text-sm text-muted-foreground">
            <EyeOff className="size-4" /> {t("giftHiddenFromYou")}
          </p>
        ) : (
          <div className="grid gap-4">
            <form
              className="grid gap-2"
              onSubmit={(e) => {
                e.preventDefault();
                void add();
              }}
            >
              <Input dir="auto" value={title} onChange={(e) => setTitle(e.target.value)} placeholder={t("giftIdea")} aria-label={t("giftIdea")} />
              <div className="flex gap-2">
                <Input inputMode="decimal" value={price} onChange={(e) => setPrice(e.target.value)} placeholder={t("giftPrice")} aria-label={t("giftPrice")} className="w-32" />
                <Input type="url" dir="ltr" value={url} onChange={(e) => setUrl(e.target.value)} placeholder={t("giftLink")} aria-label={t("giftLink")} />
              </div>
              {!event && (
                <select
                  value={forMember}
                  onChange={(e) => setForMember(e.target.value)}
                  aria-label={t("giftFor")}
                  className="h-9 rounded-md border bg-transparent px-2 text-sm"
                >
                  <option value="">{`${t("giftFor")}: ${t("giftChoose")}`}</option>
                  {Object.values(members)
                    .filter((m) => m.id !== me)
                    .map((m) => (
                      <option key={m.id} value={m.id}>
                        {m.display_name}
                      </option>
                    ))}
                </select>
              )}
              <Button type="submit" disabled={saving || !title.trim() || (!event && !forMember)}>
                <Plus className="size-4" /> {t("giftAdd")}
              </Button>
            </form>
            {shown.length === 0 && <p className="text-sm text-muted-foreground">{t("giftEmpty")}</p>}
            {groups.map(([name, list]) => (
              <section key={name} className="grid gap-1.5">
                {!event && <h3 className="text-xs font-semibold text-muted-foreground">🎁 {name}</h3>}
                <ul className="grid gap-1.5">
                  {list.map((g) => {
                    const mine = g.taken_by === me;
                    const buyer = g.taken_by ? members[g.taken_by]?.display_name : null;
                    return (
                      <li key={g.id} className="flex items-center gap-2 rounded-lg border px-3 py-2 text-sm">
                        <span className="flex-1">
                          <span className={g.taken_by && !mine ? "line-through" : undefined}>{g.title}</span>
                          {(g.price != null || g.taken_by) && (
                            <span className="block text-xs text-muted-foreground">
                              {[g.price != null ? `₪${Math.round(g.price)}` : null, g.taken_by ? (mine ? t("giftTakenByMe") : t("giftTakenBy").replace("{name}", buyer ?? "?")) : null]
                                .filter(Boolean)
                                .join(" · ")}
                            </span>
                          )}
                        </span>
                        {g.url && /^https?:\/\//.test(g.url) && (
                          <a href={g.url} target="_blank" rel="noopener noreferrer" aria-label={t("giftLink")} className="text-muted-foreground hover:text-foreground">
                            <ExternalLink className="size-4" />
                          </a>
                        )}
                        {(!g.taken_by || mine) && (
                          <Button variant="outline" size="sm" onClick={() => void setTaken(g, !mine)}>
                            {mine ? t("giftUntake") : t("giftTake")}
                          </Button>
                        )}
                        <Button variant="ghost" size="icon" className="size-7" aria-label={t("delete")} onClick={() => void remove(g)}>
                          <Trash2 className="size-3.5" />
                        </Button>
                      </li>
                    );
                  })}
                </ul>
              </section>
            ))}
          </div>
        )}
      </DialogContent>
    </Dialog>
  );
}
