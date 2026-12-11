"use client";

import { LinkifiedText } from "@/components/common/bidi-text";
import { useEffect, useRef, useState } from "react";
import { formatDistanceToNow } from "date-fns";
import { he, enUS } from "date-fns/locale";
import { MessageCircle, Send, Trash2 } from "lucide-react";
import { toast } from "sonner";
import { createClient } from "@/lib/supabase/client";
import { useAppStore } from "@/lib/store/app-store";
import { useIdentity } from "@/lib/identity";
import { useLocaleStore, useT } from "@/lib/i18n/store";
import { Button } from "@/components/ui/button";
import { Label } from "@/components/ui/label";
import { Textarea } from "@/components/ui/textarea";
import { MemberAvatar } from "@/components/identity/member-avatar";

type Comment = { id: string; task_id: string; author_id: string; body: string; created_at: string };

// task_comments is newer than the generated Database types.
const table = () => createClient().from("task_comments" as never) as unknown as ReturnType<ReturnType<typeof createClient>["from"]>;

/** A short conversation on a task ("which conditioner?"). Each message is pushed at once to the people on the task. */
export function TaskComments({ taskId }: { taskId: string }) {
  const t = useT();
  const locale = useLocaleStore((s) => s.locale);
  const members = useAppStore((s) => s.members);
  const memberId = useIdentity((s) => s.actingMemberId);
  const [comments, setComments] = useState<Comment[]>([]);
  const [draft, setDraft] = useState("");
  const [sending, setSending] = useState(false);
  const endRef = useRef<HTMLDivElement>(null);

  useEffect(() => {
    let cancelled = false;
    const supabase = createClient();
    void table()
      .select("id, task_id, author_id, body, created_at")
      .eq("task_id", taskId)
      .order("created_at")
      .then(({ data }: { data: unknown }) => {
        if (!cancelled && Array.isArray(data)) setComments(data as Comment[]);
      });
    // New messages from the other people on the task appear while the editor is open.
    const channel = supabase
      .channel(`task-comments:${taskId}:${crypto.randomUUID()}`)
      .on(
        "postgres_changes" as never,
        { event: "*", schema: "public", table: "task_comments", filter: `task_id=eq.${taskId}` },
        (payload: { eventType: string; new: Comment; old: { id?: string } }) => {
          setComments((current) => {
            if (payload.eventType === "DELETE") return current.filter((c) => c.id !== payload.old?.id);
            if (current.some((c) => c.id === payload.new.id)) return current;
            return [...current, payload.new].sort((a, b) => a.created_at.localeCompare(b.created_at));
          });
        },
      )
      .subscribe();
    return () => {
      cancelled = true;
      void supabase.removeChannel(channel);
    };
  }, [taskId]);

  useEffect(() => {
    endRef.current?.scrollIntoView({ block: "nearest" });
  }, [comments.length]);

  async function send() {
    const body = draft.trim();
    if (!body || !memberId || sending) return;
    setSending(true);
    const { data, error } = await table()
      .insert({ task_id: taskId, author_id: memberId, body } as never)
      .select("id, task_id, author_id, body, created_at")
      .single();
    setSending(false);
    if (error || !data) {
      toast.error(t("commentFailed"));
      return;
    }
    setDraft("");
    const saved = data as unknown as Comment;
    setComments((current) => (current.some((c) => c.id === saved.id) ? current : [...current, saved]));
  }

  async function remove(id: string) {
    const { error } = await table().delete().eq("id", id);
    if (error) toast.error(t("commentFailed"));
    else setComments((current) => current.filter((c) => c.id !== id));
  }

  return (
    <div className="grid gap-2">
      <Label className="flex items-center gap-1.5">
        <MessageCircle className="size-3.5" /> {t("taskChat")}
      </Label>
      {comments.length === 0 ? (
        <p className="text-xs text-muted-foreground">{t("taskChatEmpty")}</p>
      ) : (
        <ul className="grid max-h-64 gap-2 overflow-y-auto">
          {comments.map((c) => {
            const author = members[c.author_id];
            const mine = c.author_id === memberId;
            return (
              <li key={c.id} className={`flex items-start gap-2 ${mine ? "flex-row-reverse" : ""}`}>
                <MemberAvatar member={author} className="size-6" emojiClassName="text-base leading-none" fallbackEmoji="❔" />
                <div className={`group max-w-[80%] rounded-2xl px-3 py-1.5 text-sm ${mine ? "bg-primary text-primary-foreground" : "bg-muted"}`}>
                  <p className="text-[11px] opacity-75">
                    {author?.display_name ?? t("guest")} ·{" "}
                    {formatDistanceToNow(new Date(c.created_at), { addSuffix: true, locale: locale === "he" ? he : enUS })}
                  </p>
                  <LinkifiedText text={c.body} className={`block whitespace-pre-wrap break-words ${mine ? "[&_a]:text-primary-foreground" : ""}`} />
                </div>
                {mine && (
                  <Button variant="ghost" size="icon-sm" aria-label={t("delete")} onClick={() => void remove(c.id)}>
                    <Trash2 className="size-3" />
                  </Button>
                )}
              </li>
            );
          })}
          <div ref={endRef} />
        </ul>
      )}
      <div className="flex items-end gap-2">
        <Textarea
          dir="auto"
          rows={1}
          value={draft}
          maxLength={2000}
          placeholder={t("taskChatPlaceholder")}
          onChange={(e) => setDraft(e.target.value)}
          onKeyDown={(e) => {
            if (e.key === "Enter" && !e.shiftKey) {
              e.preventDefault();
              void send();
            }
          }}
          className="min-h-9 flex-1 resize-none"
        />
        <Button size="icon" disabled={!draft.trim() || sending} aria-label={t("taskChatSend")} onClick={() => void send()}>
          <Send className="size-4 rtl:-scale-x-100" />
        </Button>
      </div>
      <p className="text-xs text-muted-foreground">{t("taskChatHint")}</p>
    </div>
  );
}
