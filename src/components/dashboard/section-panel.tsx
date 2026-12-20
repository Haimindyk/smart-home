"use client";

import { forwardRef, useRef, useState } from "react";
import { useSortable } from "@dnd-kit/sortable";
import { GripVertical, Link2, Lock, MoreVertical, NotebookPen, Pencil, Trash2 } from "lucide-react";
import { useAppStore } from "@/lib/store/app-store";
import { useT } from "@/lib/i18n/store";
import { useSectionStats } from "@/lib/hooks/use-section-stats";
import { useNow } from "@/lib/hooks/use-now";
import { Button } from "@/components/ui/button";
import { Input } from "@/components/ui/input";
import { Textarea } from "@/components/ui/textarea";
import { Progress } from "@/components/ui/progress";
import {
  DropdownMenuCheckboxItem,
  DropdownMenu,
  DropdownMenuContent,
  DropdownMenuItem,
  DropdownMenuTrigger,
} from "@/components/ui/dropdown-menu";
import { TaskList } from "@/components/tasks/task-list";
import { RenewalsList } from "@/components/renewals/renewals-list";
import { ChoreQuickAdd } from "@/components/chores/chore-quick-add";
import { ChoreRow } from "@/components/chores/chore-row";
import { PriceComparisonButton } from "@/components/shopping/price-comparison-button";
import { ShareWhatsappButton } from "@/components/shopping/share-whatsapp-button";
import { ReceiptScanButton } from "@/components/shopping/receipt-scan-button";
import { GuestLinkDialog } from "@/components/dashboard/guest-link-dialog";
import { excludedChainsForSection } from "@/lib/price-comparison/chains";
import { SECTION_TOOLS, sectionTools } from "@/lib/sections/tools";
import { sortByPosition } from "@/lib/ordering/rank";
import { cn } from "@/lib/utils";
import type { Section, SectionKind } from "@/types/domain";

// Flat, solid category colors (no gradients) — distinct hues for wayfinding
// between section kinds, kept separate from the app's own accent color.
const KIND_COLOR: Record<SectionKind, string> = {
  tasks: "bg-indigo-500",
  shopping: "bg-emerald-500",
  chores: "bg-rose-500",
  info: "bg-sky-500",
  medical: "bg-pink-500",
  documents: "bg-amber-500",
  renewals: "bg-teal-500",
};

type DragHandleProps = Partial<Pick<ReturnType<typeof useSortable>, "attributes" | "listeners">>;

export const SectionPanel = forwardRef<HTMLDivElement, { section: Section; dragHandleProps?: DragHandleProps; style?: React.CSSProperties }>(
  function SectionPanel({ section, dragHandleProps, style }, ref) {
    const renameSection = useAppStore((s) => s.renameSection);
    const deleteSection = useAppStore((s) => s.deleteSection);
    const updateSectionTools = useAppStore((s) => s.updateSectionTools);
    const updateSectionNote = useAppStore((s) => s.updateSectionNote);
    const chores = useAppStore((s) => s.chores);
    const tasks = useAppStore((s) => s.tasks);
    const stats = useSectionStats(section);
    const t = useT();
    const [renaming, setRenaming] = useState(false);
    const [guestOpen, setGuestOpen] = useState(false);
    const cancelRename = useRef(false);
    const [name, setName] = useState(section.name);
    const [editingNote, setEditingNote] = useState(false);
    const [note, setNote] = useState(section.description ?? "");
    const now = useNow();

    const progress = stats.total > 0 ? Math.round((stats.completed / stats.total) * 100) : 0;

    const choreItems =
      section.kind === "chores"
        ? sortByPosition(Object.values(chores).filter((c) => c.section_id === section.id && !c.deleted_at))
        : [];
    const dueChores = choreItems.filter((c) => new Date(c.next_due_at).getTime() <= now);
    const notDueChores = choreItems.filter((c) => new Date(c.next_due_at).getTime() > now);

    const tools = sectionTools(section);
    const shoppingItems =
      tools.size > 0
        ? Object.values(tasks)
            .filter((task) => task.section_id === section.id && !task.deleted_at && !task.is_note && !task.is_completed)
            .map((task) => ({ id: task.id, title: task.title, notes: task.notes }))
        : [];

    return (
      <div
        ref={ref}
        id={`section-${section.id}`}
        style={style}
        className="glass surface-shadow relative scroll-mt-32 overflow-hidden rounded-3xl p-4 ring-1 ring-border/40 sm:p-5"
      >
        <div className={cn("absolute inset-x-0 top-0 h-1.5", KIND_COLOR[section.kind])} />
        <div className="mb-3 flex items-center gap-2.5">
          {dragHandleProps && (
            <button
              {...dragHandleProps.attributes}
              {...dragHandleProps.listeners}
              className="cursor-grab touch-none text-muted-foreground/50 hover:text-muted-foreground"
              aria-label={t("drag")}
            >
              <GripVertical className="size-4" />
            </button>
          )}
          <div className="rounded-2xl bg-black/5 p-1 ring-1 ring-black/5 dark:bg-white/5 dark:ring-white/10">
            <div
              className={cn(
                "flex size-8 shrink-0 items-center justify-center rounded-xl text-lg shadow-[inset_0_1px_1px_rgba(255,255,255,0.25)]",
                KIND_COLOR[section.kind]
              )}
            >
              {section.emoji}
            </div>
          </div>

          {renaming ? (
            <Input
              autoFocus
              dir="auto"
              value={name}
              onChange={(e) => setName(e.target.value)}
              onBlur={() => {
                if (!cancelRename.current && name.trim() && name.trim() !== section.name) {
                  void renameSection(section.id, name.trim(), section.emoji ?? undefined);
                }
                cancelRename.current = false;
                setRenaming(false);
              }}
              onKeyDown={(e) => {
                if (e.key === "Enter") e.currentTarget.blur();
                if (e.key === "Escape") {
                  cancelRename.current = true;
                  e.currentTarget.blur();
                }
              }}
              className="h-8 flex-1 text-base font-semibold"
            />
          ) : (
            <h2 dir="auto" className="flex min-w-0 flex-1 items-center gap-1.5 text-xl font-bold tracking-tight">
              {/* Clicking the name renames the category in place; Enter or clicking away saves, Escape cancels. */}
              <button
                type="button"
                onClick={() => {
                  setName(section.name);
                  setRenaming(true);
                }}
                title={t("rename")}
                className="-mx-1.5 min-w-0 truncate rounded-lg px-1.5 text-start transition-colors hover:bg-accent/60 focus-visible:ring-2 focus-visible:ring-ring/50 focus-visible:outline-none"
              >
                {section.name}
              </button>
              {section.board_id && (
                <Lock className="size-4 shrink-0 text-muted-foreground" aria-label={t("personalSectionBadge")}>
                  <title>{t("personalSectionBadge")}</title>
                </Lock>
              )}
            </h2>
          )}

          {section.kind !== "info" && (
            <>
              <span className="shrink-0 text-xs tabular-nums text-muted-foreground sm:hidden">
                {stats.completed}/{stats.total}
              </span>
              <span className="hidden shrink-0 text-xs tabular-nums text-muted-foreground sm:inline">
                {stats.pending} {t("pending")} · {stats.completed} {t("completed")}
              </span>
            </>
          )}

          <DropdownMenu>
            <DropdownMenuTrigger render={<Button variant="ghost" size="icon" className="size-7 shrink-0" />}>
              <MoreVertical className="size-4" />
            </DropdownMenuTrigger>
            <DropdownMenuContent align="end">
              <DropdownMenuItem
                onClick={() => {
                  setName(section.name);
                  setRenaming(true);
                }}
              >
                <Pencil className="size-4" /> {t("rename")}
              </DropdownMenuItem>
              <DropdownMenuItem
                onClick={() => {
                  setNote(section.description ?? "");
                  setEditingNote(true);
                }}
              >
                <NotebookPen className="size-4" /> {t("editNote")}
              </DropdownMenuItem>
              {(section.kind === "tasks" || section.kind === "shopping") &&
                SECTION_TOOLS.map((tool) => (
                  <DropdownMenuCheckboxItem
                    key={tool}
                    checked={tools.has(tool)}
                    onCheckedChange={(on) =>
                      void updateSectionTools(section.id, SECTION_TOOLS.filter((x) => (x === tool ? on : tools.has(x))))
                    }
                  >
                    {t(tool === "scan" ? "toolScan" : tool === "share" ? "toolShare" : "toolPrices")}
                  </DropdownMenuCheckboxItem>
                ))}
              {!section.board_id && (
                <DropdownMenuItem onClick={() => setGuestOpen(true)}>
                  <Link2 className="size-4" /> {t("guestLink")}
                </DropdownMenuItem>
              )}
              <DropdownMenuItem variant="destructive" onClick={() => void deleteSection(section.id)}>
                <Trash2 className="size-4" /> {t("delete")}
              </DropdownMenuItem>
            </DropdownMenuContent>
          </DropdownMenu>
          <GuestLinkDialog sectionId={section.id} sectionName={section.name} open={guestOpen} onOpenChange={setGuestOpen} />
        </div>

        {(tools.has("prices") || tools.has("share") || section.kind === "shopping") && (
          <div className="mb-3 flex flex-col gap-2 sm:flex-row">
            {section.kind === "shopping" && <ReceiptScanButton sectionId={section.id} />}
            {tools.has("prices") && <PriceComparisonButton items={shoppingItems} excludeChains={excludedChainsForSection(section.name)} />}
            {tools.has("share") && <ShareWhatsappButton sectionName={section.name} items={shoppingItems} />}
          </div>
        )}

        {section.kind !== "info" && (
          <Progress
            value={progress}
            className="mb-4 h-1.5 bg-muted/70 [&>div]:bg-primary"
          />
        )}

        {editingNote ? (
          <Textarea
            autoFocus
            dir="auto"
            value={note}
            onChange={(e) => setNote(e.target.value)}
            onBlur={() => {
              void updateSectionNote(section.id, note.trim() || null);
              setEditingNote(false);
            }}
            placeholder={t("sectionNotePlaceholder")}
            rows={2}
            className="mb-3 text-sm"
          />
        ) : (
          section.description && (
            <button
              dir="auto"
              onClick={() => {
                setNote(section.description ?? "");
                setEditingNote(true);
              }}
              className="mb-3 w-full rounded-xl bg-muted/60 px-3 py-2 text-start text-sm text-muted-foreground transition-colors hover:bg-muted"
            >
              {section.description}
            </button>
          )
        )}

        {section.kind === "chores" ? (
          <div className="flex flex-col gap-2">
            <ChoreQuickAdd sectionId={section.id} />
            {choreItems.length === 0 && (
              <p className="py-8 text-center text-sm text-muted-foreground">{t("noTasksYet")}</p>
            )}
            {dueChores.map((chore) => (
              <ChoreRow key={chore.id} chore={chore} />
            ))}
            {notDueChores.map((chore) => (
              <ChoreRow key={chore.id} chore={chore} />
            ))}
          </div>
        ) : section.kind === "renewals" ? (
          <RenewalsList section={section} />
        ) : (
          <TaskList section={section} />
        )}
      </div>
    );
  }
);
