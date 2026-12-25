"use client";

import { RENEWAL_PERIODS, renewalPeriodLabel } from "@/lib/renewals/next";
import { TASK_REPEATS, repeatKey, repeatLabel } from "@/lib/tasks/recurrence";
import { useRef, useState } from "react";
import { isStaple, withStaple } from "@/lib/shopping/staples";
import { format } from "date-fns";
import { CalendarIcon, MapPin, Paperclip, Repeat, Trash2, X } from "lucide-react";
import { useAppStore } from "@/lib/store/app-store";
import { useIdentity } from "@/lib/identity";
import { useLocaleStore, useT } from "@/lib/i18n/store";
import { AttachmentRow } from "@/components/attachments/attachment-row";
import { LinkifiedText } from "@/components/common/bidi-text";
import {
  Sheet,
  SheetContent,
  SheetHeader,
  SheetTitle,
  SheetFooter,
} from "@/components/ui/sheet";
import { Input } from "@/components/ui/input";
import { Textarea } from "@/components/ui/textarea";
import { Button } from "@/components/ui/button";
import { Label } from "@/components/ui/label";
import { Switch } from "@/components/ui/switch";
import { Calendar } from "@/components/ui/calendar";
import {
  Select,
  SelectContent,
  SelectItem,
  SelectTrigger,
  SelectValue,
} from "@/components/ui/select";
import { AssigneeMultiSelect } from "@/components/tasks/assignee-multi-select";
import { MemberAvatar } from "@/components/identity/member-avatar";
import { ReminderPicker } from "@/components/tasks/reminder-picker";
import { TaskComments } from "@/components/tasks/task-comments";
import { PlaceLinks } from "@/components/common/place-links";
import type { Task, SectionKind } from "@/types/domain";

const PRIORITIES = [
  { value: "0", labelHe: "ללא", labelEn: "None" },
  { value: "1", labelHe: "נמוכה", labelEn: "Low" },
  { value: "2", labelHe: "בינונית", labelEn: "Medium" },
  { value: "3", labelHe: "דחוף", labelEn: "Urgent" },
];

export function TaskEditorSheet({
  taskId,
  sectionKind,
  onOpenChange,
}: {
  taskId: string | null;
  sectionKind: SectionKind;
  onOpenChange: (open: boolean) => void;
}) {
  const task = useAppStore((s) => (taskId ? s.tasks[taskId] : undefined));
  const members = useAppStore((s) => s.members);
  const sections = useAppStore((s) => s.sections);
  const attachments = useAppStore((s) => s.attachments);
  const updateTask = useAppStore((s) => s.updateTask);
  const softDeleteTask = useAppStore((s) => s.softDeleteTask);
  const addAttachment = useAppStore((s) => s.addAttachment);
  const actingMemberId = useIdentity((s) => s.actingMemberId);
  const t = useT();
  const locale = useLocaleStore((s) => s.locale);
  const fileInputRef = useRef<HTMLInputElement>(null);
  const [uploading, setUploading] = useState(false);
  const [dateOpen, setDateOpen] = useState(false);

  const [local, setLocal] = useState<Task | undefined>(task);
  const [tagInput, setTagInput] = useState("");
  // Re-sync `local` whenever the store's task reference changes (own commits or
  // a realtime echo from another device) — adjusting state during render per
  // https://react.dev/learn/you-might-not-need-an-effect#adjusting-some-state-when-a-prop-changes
  const [syncedTask, setSyncedTask] = useState(task);
  if (task !== syncedTask) {
    setSyncedTask(task);
    setLocal(task);
    setDateOpen(false);
  }

  if (!task || !local) return null;

  const taskAttachments = Object.values(attachments).filter((a) => a.task_id === taskId);

  function commit(patch: Partial<Task>) {
    if (!taskId) return;
    setLocal((prev) => (prev ? { ...prev, ...patch } : prev));
    void updateTask(taskId, patch);
  }

  async function handleFilePicked(e: React.ChangeEvent<HTMLInputElement>) {
    const file = e.target.files?.[0];
    e.target.value = "";
    if (!file || !taskId) return;
    setUploading(true);
    await addAttachment({ taskId, file, createdBy: actingMemberId });
    setUploading(false);
  }

  return (
    <Sheet open={!!taskId} onOpenChange={onOpenChange}>
      <SheetContent
        side="bottom"
        className="mx-auto max-h-[90vh] max-w-2xl overflow-y-auto rounded-t-2xl"
      >
        <SheetHeader>
          <SheetTitle className="sr-only">{local.title}</SheetTitle>
        </SheetHeader>
        <div className="flex flex-col gap-5 px-4 pb-4">
          <div className="flex items-start gap-2">
            <Input
              value={local.emoji ?? ""}
              onChange={(e) => commit({ emoji: e.target.value.slice(0, 4) })}
              placeholder="🙂"
              className="w-14 text-center text-lg"
            />
            <Input
              dir="auto"
              value={local.title}
              onChange={(e) => setLocal({ ...local, title: e.target.value })}
              onBlur={(e) => commit({ title: e.target.value })}
              className="flex-1 text-base font-medium"
            />
          </div>

          <div className="grid gap-2">
            <Label>{t("notes")}</Label>
            <Textarea
              dir="auto"
              value={local.notes ?? ""}
              onChange={(e) => setLocal({ ...local, notes: e.target.value })}
              onBlur={(e) => commit({ notes: e.target.value || null })}
              rows={3}
            />
            {/https?:\/\//.test(local.notes ?? "") && (
              <LinkifiedText
                text={(local.notes ?? "").match(/https?:\/\/[^\s]+/g)?.join("\n") ?? ""}
                className="grid gap-1 whitespace-pre-line break-all text-xs"
              />
            )}
          </div>

          <div className="grid gap-2">
            <Label>{t("attachments")}</Label>
            <div className="flex flex-wrap items-start gap-2">
              {taskAttachments.map((attachment) => (
                <AttachmentRow key={attachment.id} attachment={attachment} />
              ))}
              <button
                type="button"
                onClick={() => fileInputRef.current?.click()}
                disabled={uploading}
                className="flex size-24 shrink-0 flex-col items-center justify-center gap-1 rounded-xl border border-dashed text-muted-foreground transition-colors hover:bg-accent/40 disabled:opacity-50"
              >
                <Paperclip className="size-5" />
                <span className="text-[10px]">{t("addAttachment")}</span>
              </button>
              <input
                ref={fileInputRef}
                type="file"
                accept="image/*,application/pdf,video/*,audio/*"
                className="hidden"
                onChange={(e) => void handleFilePicked(e)}
              />
            </div>
          </div>

          {sectionKind !== "info" && (
            <div className="flex items-center justify-between gap-3 rounded-lg border p-3">
              <Label className="font-normal">{t("infoOnly")}</Label>
              <Switch
                checked={local.is_note}
                onCheckedChange={(checked) => commit({ is_note: checked })}
              />
            </div>
          )}

          {!local.is_note && (
            <>
              <div className="grid grid-cols-2 gap-4">
                <div className="grid gap-2">
                  <Label>{t("dueDate")}</Label>
                  <Button
                    type="button"
                    variant="outline"
                    className="justify-start gap-2 font-normal"
                    onClick={() => setDateOpen((v) => !v)}
                  >
                    <CalendarIcon className="size-4" />
                    {local.due_at
                      ? local.due_end_at &&
                        new Date(local.due_end_at).toDateString() !== new Date(local.due_at).toDateString()
                        ? `${format(new Date(local.due_at), "d/M")} – ${format(new Date(local.due_end_at), "d/M/yyyy")}`
                        : format(new Date(local.due_at), "d/M/yyyy")
                      : "—"}
                  </Button>
                </div>

                <div className="grid gap-2">
                  <Label>{t("priority")}</Label>
                  <Select
                    value={String(local.priority ?? 0)}
                    onValueChange={(v) => commit({ priority: Number(v) })}
                  >
                    <SelectTrigger>
                      <SelectValue>
                        {(v: string) =>
                          PRIORITIES.find((p) => p.value === v)?.[locale === "he" ? "labelHe" : "labelEn"]
                        }
                      </SelectValue>
                    </SelectTrigger>
                    <SelectContent>
                      {PRIORITIES.map((p) => (
                        <SelectItem key={p.value} value={p.value}>
                          {p[locale === "he" ? "labelHe" : "labelEn"]}
                        </SelectItem>
                      ))}
                    </SelectContent>
                  </Select>
                </div>
              </div>

              {dateOpen && (
                // Rendered inline rather than in a Popover: a Popover's portal
                // stacks against this Sheet's own backdrop, and the backdrop
                // wins the hit-test — clicking a day was silently closing the
                // whole sheet instead of picking a date (verified via
                // elementFromPoint at the click coordinates). Inline has no
                // competing portal, so it's just reliable.
                <div className="flex justify-center rounded-lg border p-1">
                  {/* range mode so a single click just sets a due date, same
                      as before, and a second click sets an end date — no
                      separate toggle/second calendar needed. */}
                  <Calendar
                    mode="range"
                    selected={
                      local.due_at
                        ? { from: new Date(local.due_at), to: local.due_end_at ? new Date(local.due_end_at) : undefined }
                        : undefined
                    }
                    onSelect={(range) => {
                      if (!range?.from) {
                        commit({ due_at: null, due_end_at: null });
                        return;
                      }
                      const sameDay = range.to && range.to.getTime() === range.from.getTime();
                      const patch: Partial<Task> = {
                        due_at: range.from.toISOString(),
                        due_end_at: range.to && !sameDay ? range.to.toISOString() : null,
                      };
                      commit(patch);
                    }}
                    className="w-full [--cell-size:--spacing(9)]"
                    classNames={{ root: "w-full", month: "w-full" }}
                  />
                </div>
              )}

              {sectionKind !== "renewals" && sectionKind !== "shopping" && sectionKind !== "info" && sectionKind !== "documents" && !local.is_note && (
                <div className="grid gap-2">
                  <Label className="gap-1"><Repeat className="size-3.5" />{t("taskRepeat")}</Label>
                  <select
                    className="h-9 rounded-md border bg-transparent px-2 text-sm"
                    value={repeatKey(local.recurrence)}
                    onChange={(e) => {
                      const picked = TASK_REPEATS.find((r) => r.key === e.target.value);
                      if (picked) commit({ recurrence: picked.rule });
                    }}
                  >
                    {repeatKey(local.recurrence) === "custom" && (
                      <option value="custom">{repeatLabel(local.recurrence, t)}</option>
                    )}
                    {TASK_REPEATS.map((r) => (
                      <option key={r.key} value={r.key}>{repeatLabel(r.rule, t)}</option>
                    ))}
                  </select>
                  {local.recurrence && (
                    <p className="text-xs text-muted-foreground">
                      {local.due_at ? t("taskRepeatHint") : t("taskRepeatNeedsDate")}
                    </p>
                  )}
                </div>
              )}

              {!local.is_completed && <ReminderPicker taskId={local.id} dueAt={local.due_at} />}

              <TaskComments taskId={local.id} />

              <div className="grid grid-cols-2 gap-4">
                <div className="grid gap-2">
                  <Label>{t("assignee")}</Label>
                  <AssigneeMultiSelect
                    assigneeKind={local.assignee_kind}
                    assigneeMemberIds={local.assignee_member_ids}
                    onChange={(next) => commit(next)}
                  />
                </div>

                <div className="grid gap-2">
                  <Label>{t("doneBy")}</Label>
                  <p className="flex h-8 items-center gap-1.5 text-sm text-muted-foreground">
                    {local.completed_by ? (
                      <>
                        <MemberAvatar
                          member={members[local.completed_by]}
                          className="size-5"
                        />
                        {members[local.completed_by]?.display_name ?? "?"}
                      </>
                    ) : (
                      "—"
                    )}
                  </p>
                </div>
              </div>

              {sectionKind === "renewals" && (
                <div className="grid grid-cols-3 gap-3">
                  <div className="grid gap-2">
                    <Label>{t("renewalProvider")}</Label>
                    <Input
                      dir="auto"
                      value={local.provider ?? ""}
                      onChange={(e) => setLocal({ ...local, provider: e.target.value })}
                      onBlur={(e) => commit({ provider: e.target.value.trim() || null })}
                    />
                  </div>
                  <div className="grid gap-2">
                    <Label>{t("renewalAmount")}</Label>
                    <Input
                      type="number"
                      inputMode="decimal"
                      value={local.price ?? ""}
                      onChange={(e) => setLocal({ ...local, price: e.target.value === "" ? null : Number(e.target.value) })}
                      onBlur={(e) => commit({ price: e.target.value === "" ? null : Number(e.target.value) })}
                    />
                  </div>
                  <div className="grid gap-2">
                    <Label>{t("renewalRepeat")}</Label>
                    <select
                      className="h-9 rounded-md border bg-transparent px-2 text-sm"
                      value={local.repeat_months ?? ""}
                      onChange={(e) => commit({ repeat_months: e.target.value === "" ? null : Number(e.target.value) })}
                    >
                      {RENEWAL_PERIODS.map((m) => (
                        <option key={m ?? "once"} value={m ?? ""}>
                          {renewalPeriodLabel(m, t)}
                        </option>
                      ))}
                    </select>
                  </div>
                </div>
              )}

              {sectionKind !== "shopping" && sectionKind !== "documents" && (
                <div className="grid gap-2">
                  <Label className="gap-1"><MapPin className="size-3.5" />{t("taskLocation")}</Label>
                  <Input
                    dir="auto"
                    maxLength={200}
                    placeholder={t("taskLocationPlaceholder")}
                    value={local.location ?? ""}
                    onChange={(e) => setLocal({ ...local, location: e.target.value })}
                    onBlur={(e) => commit({ location: e.target.value.trim().slice(0, 200) || null })}
                  />
                  <PlaceLinks place={local.location} />
                </div>
              )}

              {sectionKind === "shopping" && (
                <div className="grid grid-cols-3 gap-3">
                  <div className="grid gap-2">
                    <Label>{t("quantity")}</Label>
                    <Input
                      value={local.quantity ?? ""}
                      onChange={(e) =>
                        setLocal({
                          ...local,
                          quantity:
                            e.target.value === ""
                              ? null
                              : Number(e.target.value),
                        })
                      }
                      onBlur={(e) =>
                        commit({
                          quantity:
                            e.target.value === ""
                              ? null
                              : Number(e.target.value),
                        })
                      }
                      type="number"
                    />
                  </div>
                  <div className="grid gap-2">
                    <Label>{t("price")}</Label>
                    <Input
                      value={local.price ?? ""}
                      onChange={(e) =>
                        setLocal({
                          ...local,
                          price:
                            e.target.value === ""
                              ? null
                              : Number(e.target.value),
                        })
                      }
                      onBlur={(e) =>
                        commit({
                          price:
                            e.target.value === ""
                              ? null
                              : Number(e.target.value),
                        })
                      }
                      type="number"
                    />
                  </div>
                  <div className="grid gap-2">
                    <Label>{t("brand")}</Label>
                    <Input
                      dir="auto"
                      value={local.brand ?? ""}
                      onChange={(e) =>
                        setLocal({ ...local, brand: e.target.value })
                      }
                      onBlur={(e) => commit({ brand: e.target.value || null })}
                    />
                  </div>
                </div>
              )}
            </>
          )}

          {sectionKind === "shopping" && (
            <label className="flex items-center gap-2 text-sm">
              <input
                type="checkbox"
                checked={isStaple(local)}
                onChange={(e) => commit({ tags: withStaple(local.tags, e.target.checked) })}
              />
              {t("stapleItem")}
            </label>
          )}

          <div className="grid gap-2">
            <Label>{t("tags")}</Label>
            <div className="flex flex-wrap gap-1.5">
              {local.tags.map((tag) => (
                <Button
                  key={tag}
                  variant="secondary"
                  size="sm"
                  className="h-6 gap-1 rounded-full px-2 text-xs"
                  onClick={() =>
                    commit({ tags: local.tags.filter((tg) => tg !== tag) })
                  }
                >
                  {tag}
                  <X className="size-3" />
                </Button>
              ))}
              <Input
                dir="auto"
                value={tagInput}
                onChange={(e) => setTagInput(e.target.value)}
                onKeyDown={(e) => {
                  if (e.key === "Enter" && tagInput.trim()) {
                    commit({
                      tags: [...new Set([...local.tags, tagInput.trim()])],
                    });
                    setTagInput("");
                  }
                }}
                placeholder="#"
                className="h-6 w-20 border-none px-1 text-xs shadow-none"
              />
            </div>
          </div>

          <div className="grid gap-2">
            <Label>{t("moveToSection")}</Label>
            <Select
              value={local.section_id}
              onValueChange={(v) => v && commit({ section_id: v })}
            >
              <SelectTrigger>
                <SelectValue>
                  {(v: string) =>
                    sections[v] ? `${sections[v].emoji} ${sections[v].name}` : v
                  }
                </SelectValue>
              </SelectTrigger>
              <SelectContent>
                {Object.values(sections)
                  .filter((s) => !s.deleted_at)
                  .map((s) => (
                    <SelectItem key={s.id} value={s.id}>
                      {s.emoji} {s.name}
                    </SelectItem>
                  ))}
              </SelectContent>
            </Select>
          </div>
        </div>

        <SheetFooter className="flex-row justify-between border-t pt-4">
          <Button
            variant="destructive"
            size="sm"
            className="gap-2"
            onClick={() => {
              softDeleteTask(taskId!);
              onOpenChange(false);
            }}
          >
            <Trash2 className="size-4" />
            {t("delete")}
          </Button>
        </SheetFooter>
      </SheetContent>
    </Sheet>
  );
}
