"use client";

import { useEffect, useRef, useState } from "react";
import { Bot, ImagePlus, Loader2, Send, Undo2, X } from "lucide-react";
import { useAppStore } from "@/lib/store/app-store";
import { useIdentity } from "@/lib/identity";
import { useT } from "@/lib/i18n/store";
import type { MessageKey } from "@/lib/i18n/messages";
import { askAssistant } from "@/lib/assistant/client";
import { applyProposedAction } from "@/lib/assistant/apply-actions";
import type { ProposedAction } from "@/lib/assistant/types";
import { Button } from "@/components/ui/button";
import { Textarea } from "@/components/ui/textarea";
import {
  Dialog,
  DialogContent,
  DialogHeader,
  DialogTitle,
} from "@/components/ui/dialog";
import { cn } from "@/lib/utils";
import { toast } from "sonner";

type ChatAction = ProposedAction & {
  applied?: boolean;
  undone?: boolean;
  undo?: () => Promise<void>;
};

type ChatMessage = {
  id: string;
  role: "user" | "assistant";
  text: string;
  imagePreview?: string;
  proposedActions?: ChatAction[];
};

function describeAction(action: ProposedAction, t: (key: MessageKey) => string): string {
  const { tasks, chores, sections } = useAppStore.getState();
  switch (action.type) {
    case "create_task":
      return `➕ ${action.title}`;
    case "create_section":
      return `${action.emoji ?? "📁"} ${action.name}`;
    case "toggle_task_completed":
      return `✅ ${tasks[action.taskId]?.title ?? action.taskId}`;
    case "move_task": {
      const title = tasks[action.taskId]?.title ?? action.taskId;
      const sectionName = sections[action.sectionId]?.name ?? t("theNewSection");
      return `🔀 ${title} ${t("moveToConnector")} ${sectionName}`;
    }
    case "create_chore":
      return `🔁 ${action.title}`;
    case "complete_chore":
      return `✅ ${chores[action.choreId]?.title ?? action.choreId}`;
    case "create_family_event":
      return `📅 ${action.title} (${action.eventDate}${action.endDate ? ` – ${action.endDate}` : ""})`;
  }
}

function readConsent(key: string): boolean {
  try {
    return typeof window !== "undefined" && localStorage.getItem(key) === "true";
  } catch {
    return false;
  }
}

function fileToBase64(file: File): Promise<string> {
  return new Promise((resolve, reject) => {
    const reader = new FileReader();
    reader.onload = () => resolve((reader.result as string).split(",")[1] ?? "");
    reader.onerror = reject;
    reader.readAsDataURL(file);
  });
}

export function AssistantDialog({ open, onOpenChange }: { open: boolean; onOpenChange: (open: boolean) => void }) {
  const t = useT();
  const actingMemberId = useIdentity((s) => s.actingMemberId);
  const aiPrivateMessages = useAppStore((s) => s.aiPrivateMessages);
  const markPrivateMessageRead = useAppStore((s) => s.markPrivateMessageRead);
  const fileInputRef = useRef<HTMLInputElement>(null);
  const seededPrivateMessageIds = useRef<Set<string>>(new Set());
  const endRef = useRef<HTMLDivElement>(null);

  const [messages, setMessages] = useState<ChatMessage[]>([]);
  const [input, setInput] = useState("");
  const [pendingImage, setPendingImage] = useState<{ file: File; previewUrl: string } | null>(null);
  const [sending, setSending] = useState(false);
  // Nothing goes to Google until this member agrees on this device (App Store 5.1.1/5.1.2).
  const consentKey = `assistantAIConsent.${actingMemberId ?? "none"}`;
  const [consentChoices, setConsentChoices] = useState<Record<string, boolean>>({});
  const consented = consentChoices[consentKey] ?? readConsent(consentKey);
  function setConsent(value: boolean) {
    try {
      if (value) localStorage.setItem(consentKey, "true");
      else localStorage.removeItem(consentKey);
    } catch {}
    setConsentChoices((prev) => ({ ...prev, [consentKey]: value }));
  }

  useEffect(() => {
    if (!open) return;
    endRef.current?.scrollIntoView({ behavior: "smooth" });
  }, [open, messages, sending]);

  // A private check-in from Jessica (see personal-note-card.tsx) previously had
  // nowhere to actually reply — this drops any not-yet-shown one straight
  // into the conversation as soon as it's opened, so answering it is just
  // typing a reply like any other message.
  useEffect(() => {
    if (!open || !actingMemberId) return;
    const unseen = Object.values(aiPrivateMessages)
      .filter((m) => m.member_id === actingMemberId && !m.read_at && !seededPrivateMessageIds.current.has(m.id))
      .sort((a, b) => (a.created_at < b.created_at ? -1 : 1));
    if (unseen.length === 0) return;
    for (const m of unseen) {
      seededPrivateMessageIds.current.add(m.id);
      void markPrivateMessageRead(m.id);
    }
    setMessages((prev) => [...prev, ...unseen.map((m) => ({ id: m.id, role: "assistant" as const, text: m.summary }))]);
  }, [open, actingMemberId, aiPrivateMessages, markPrivateMessageRead]);

  async function submit() {
    const text = input.trim();
    if ((!text && !pendingImage) || !consented) return;

    const userMessage: ChatMessage = {
      id: crypto.randomUUID(),
      role: "user",
      text,
      imagePreview: pendingImage?.previewUrl,
    };
    setMessages((prev) => [...prev, userMessage]);
    setInput("");
    const image = pendingImage;
    setPendingImage(null);
    setSending(true);

    const imageBase64 = image ? await fileToBase64(image.file) : undefined;
    const result = await askAssistant({
      message: text || undefined,
      imageBase64,
      imageMimeType: image?.file.type,
      memberId: actingMemberId,
    });
    setSending(false);

    if ("error" in result) {
      const key =
        result.error === "rate_limited"
          ? "assistantRateLimited"
          : result.error === "assistant_not_configured"
            ? "assistantNotConfigured"
            : "assistantUnavailable";
      setMessages((prev) => [...prev, { id: crypto.randomUUID(), role: "assistant", text: t(key) }]);
      return;
    }

    const assistantMessageId = crypto.randomUUID();
    setMessages((prev) => [
      ...prev,
      {
        id: assistantMessageId,
        role: "assistant",
        text: result.reply || t("assistantNoReply"),
        proposedActions: result.proposedActions,
      },
    ]);

    // The user already asked for this in chat — applying it immediately
    // (rather than making them tap a second confirm button) is what "ask the
    // assistant to add milk" actually means. Each action still runs through
    // applyProposedAction, so it gets the same attribution/offline-queue/
    // realtime behavior as a human doing it directly.
    //
    // Applied strictly in order so a "create a Trips section and move these
    // tasks there" request works in one turn: the model emits a
    // create_section call followed by one move_task per item, each with
    // sectionId "NEW_SECTION" — a sentinel meaning "the section created
    // earlier in this same batch", since Gemini can't know that section's
    // real id before it's actually created.
    let newSectionId: string | null = null;
    for (let i = 0; i < result.proposedActions.length; i++) {
      const original = result.proposedActions[i];
      const action: ProposedAction =
        original.type === "move_task" && original.sectionId === "NEW_SECTION" && newSectionId
          ? { ...original, sectionId: newSectionId }
          : original;
      try {
        const { createdId, undo } = await applyProposedAction(action);
        if (action.type === "create_section" && createdId) newSectionId = createdId;
        setMessages((prev) =>
          prev.map((m) =>
            m.id === assistantMessageId
              ? { ...m, proposedActions: m.proposedActions?.map((a, idx) => (idx === i ? { ...a, applied: true, undo } : a)) }
              : m
          )
        );
      } catch {
        toast.error(t("assistantActionFailed"));
      }
    }
  }

  async function undoAction(messageId: string, index: number) {
    const msg = messages.find((m) => m.id === messageId);
    const action = msg?.proposedActions?.[index];
    if (!action?.undo) return;
    try {
      await action.undo();
      setMessages((prev) =>
        prev.map((m) =>
          m.id === messageId
            ? { ...m, proposedActions: m.proposedActions?.map((a, idx) => (idx === index ? { ...a, undone: true } : a)) }
            : m
        )
      );
    } catch {
      toast.error(t("assistantActionFailed"));
    }
  }

  return (
    <Dialog open={open} onOpenChange={onOpenChange}>
      <DialogContent className="flex max-h-[85vh] flex-col sm:max-w-lg">
        <DialogHeader>
          <DialogTitle className="flex items-center gap-2">
            <Bot className="size-4" /> {t("assistantTitle")}
          </DialogTitle>
        </DialogHeader>

        {!consented ? (
          <div className="flex flex-col gap-3 overflow-y-auto py-2 text-sm" data-testid="assistant-consent">
            <p className="font-semibold">{t("assistantConsentTitle")}</p>
            <p>{t("assistantConsentRecipient")}</p>
            <p>{t("assistantConsentData")}</p>
            <p className="text-muted-foreground">{t("assistantConsentKept")}</p>
            <div className="flex gap-2 pt-1">
              <Button onClick={() => setConsent(true)}>{t("assistantConsentAllow")}</Button>
              <Button variant="outline" onClick={() => onOpenChange(false)}>
                {t("assistantConsentDecline")}
              </Button>
            </div>
          </div>
        ) : (
        <>
        <div className="flex flex-1 flex-col gap-3 overflow-y-auto py-2">
          {messages.length === 0 && (
            <div className="flex flex-col items-center gap-2 py-8 text-center text-sm text-muted-foreground">
              <Bot className="size-8 opacity-50" />
              <p>{t("assistantEmptyState")}</p>
            </div>
          )}
          {messages.map((msg) => (
            <div key={msg.id} className={cn("flex flex-col gap-1.5", msg.role === "user" ? "items-end" : "items-start")}>
              <div
                dir="auto"
                className={cn(
                  "max-w-[85%] rounded-2xl px-3.5 py-2 text-sm",
                  msg.role === "user" ? "bg-primary text-primary-foreground" : "bg-muted"
                )}
              >
                {msg.imagePreview && (
                  // eslint-disable-next-line @next/next/no-img-element -- small inline chat preview
                  <img src={msg.imagePreview} alt="" className="mb-1.5 max-h-40 rounded-lg object-cover" />
                )}
                {msg.text}
              </div>
              {msg.proposedActions && msg.proposedActions.length > 0 && (
                <div className="flex flex-col gap-1">
                  {msg.proposedActions.some((a) => a.applied && !a.undone) && (
                    <p className="text-[11px] text-muted-foreground">{t("assistantActionsApplied")}</p>
                  )}
                  <div className="flex flex-wrap gap-1.5">
                    {msg.proposedActions.map((action, i) => (
                      <span
                        key={i}
                        dir="auto"
                        className={cn(
                          "flex items-center gap-1 rounded-full border px-3 py-1.5 text-xs font-medium",
                          action.undone
                            ? "border-border bg-muted text-muted-foreground line-through"
                            : action.applied
                              ? "border-emerald-600/40 bg-emerald-600/10 text-emerald-700 dark:text-emerald-400"
                              : "border-primary/30 bg-primary/10 text-primary"
                        )}
                      >
                        {action.applied && !action.undone ? "✓ " : ""}
                        {describeAction(action, t)}
                        {action.applied && !action.undone && action.undo && (
                          <button
                            type="button"
                            onClick={() => void undoAction(msg.id, i)}
                            aria-label={t("undo")}
                            title={t("undo")}
                            className="ms-0.5 -me-1 rounded-full p-1 hover:bg-emerald-600/20"
                          >
                            <Undo2 className="size-3.5" />
                          </button>
                        )}
                      </span>
                    ))}
                  </div>
                </div>
              )}
            </div>
          ))}
          {sending && (
            <div className="flex items-center gap-2 self-start rounded-2xl bg-muted px-3.5 py-2 text-sm text-muted-foreground">
              <Loader2 className="size-3.5 animate-spin" /> {t("assistantThinking")}
            </div>
          )}
          <div ref={endRef} />
        </div>

        <div className="flex flex-col gap-2 border-t pt-3">
          {pendingImage && (
            <div className="flex items-center gap-2 rounded-lg border p-1.5">
              {/* eslint-disable-next-line @next/next/no-img-element -- small inline attach preview */}
              <img src={pendingImage.previewUrl} alt="" className="size-10 rounded-md object-cover" />
              <span className="flex-1 truncate text-xs text-muted-foreground">{pendingImage.file.name}</span>
              <Button variant="ghost" size="icon" className="size-6" onClick={() => setPendingImage(null)}>
                <X className="size-3.5" />
              </Button>
            </div>
          )}
          <div className="flex items-end gap-2">
            <input
              ref={fileInputRef}
              type="file"
              accept="image/*"
              className="hidden"
              onChange={(e) => {
                const file = e.target.files?.[0];
                e.target.value = "";
                if (file) setPendingImage({ file, previewUrl: URL.createObjectURL(file) });
              }}
            />
            <Button
              type="button"
              variant="outline"
              size="icon"
              onClick={() => fileInputRef.current?.click()}
              aria-label={t("assistantAttachImage")}
              title={t("assistantAttachImage")}
            >
              <ImagePlus className="size-4" />
            </Button>
            <Textarea
              dir="auto"
              value={input}
              onChange={(e) => setInput(e.target.value)}
              onKeyDown={(e) => {
                if (e.key === "Enter" && !e.shiftKey) {
                  e.preventDefault();
                  void submit();
                }
              }}
              placeholder={t("assistantPlaceholder")}
              rows={1}
              className="max-h-32 min-h-9 flex-1 resize-none"
            />
            <Button
              type="button"
              size="icon"
              onClick={() => void submit()}
              disabled={sending || (!input.trim() && !pendingImage)}
              aria-label={t("send")}
            >
              <Send className="size-4 rtl:-scale-x-100" />
            </Button>
          </div>
          <button
            type="button"
            className="self-start text-xs text-muted-foreground underline"
            onClick={() => setConsent(false)}
          >
            {t("assistantConsentRevoke")}
          </button>
        </div>
        </>
        )}
      </DialogContent>
    </Dialog>
  );
}
