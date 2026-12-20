"use client";

import { useEffect, useMemo, useState } from "react";
import {
  DndContext,
  closestCenter,
  PointerSensor,
  TouchSensor,
  useSensor,
  useSensors,
  type DragEndEvent,
} from "@dnd-kit/core";
import { SortableContext, verticalListSortingStrategy } from "@dnd-kit/sortable";
import { useAppStore } from "@/lib/store/app-store";
import { useIdentity } from "@/lib/identity";
import { useT } from "@/lib/i18n/store";
import { buildTaskTree } from "@/types/domain";
import type { Section } from "@/types/domain";
import { TaskRow } from "@/components/tasks/task-row";
import { TaskEditorSheet } from "@/components/tasks/task-editor-sheet";
import { QuickAddInput } from "@/components/tasks/quick-add-input";
import { useReminders } from "@/lib/reminders/store";
import { sectionTools } from "@/lib/sections/tools";
import { boughtStaples } from "@/lib/shopping/staples";
import { Button } from "@/components/ui/button";
import { LayoutGrid, RotateCcw } from "lucide-react";
import { groupByAisle } from "@/lib/shopping/aisles";
import { useAisleMemory } from "@/lib/shopping/use-aisle-memory";

export function TaskList({ section }: { section: Section }) {
  const tasksById = useAppStore((s) => s.tasks);
  const reorderTask = useAppStore((s) => s.reorderTask);
  const actingMemberId = useIdentity((s) => s.actingMemberId);
  const t = useT();
  const [editingTaskId, setEditingTaskId] = useState<string | null>(null);
  const loadReminders = useReminders((s) => s.load);
  useEffect(() => {
    if (actingMemberId && navigator.onLine) void loadReminders(actingMemberId);
  }, [actingMemberId, loadReminders]);

  const topLevel = useMemo(() => {
    const all = Object.values(tasksById).filter((task) => task.section_id === section.id && !task.deleted_at);
    return buildTaskTree(all);
  }, [tasksById, section.id]);

  const updateTask = useAppStore((s) => s.updateTask);
  // The list grouped by supermarket department, like supermarket mode on the iPhone (remembered per list).
  const groupKey = `shopping-group.${section.id}`;
  const [byAisle, setByAisle] = useState(() => {
    try { return typeof window !== "undefined" && window.localStorage.getItem(groupKey) === "1"; } catch { return false; }
  });
  const toggleByAisle = (on: boolean) => {
    setByAisle(on);
    try { window.localStorage.setItem(groupKey, on ? "1" : "0"); } catch { /* private mode */ }
  };
  const openCount = topLevel.filter((n) => !n.is_completed).length;
  const aisleMemory = useAisleMemory(section.id, section.kind === "shopping" && byAisle);
  const grouped = useMemo(() => {
    if (section.kind !== "shopping" || !byAisle) return null;
    const open = topLevel.filter((n) => !n.is_completed);
    const done = topLevel.filter((n) => n.is_completed);
    const groups = groupByAisle(open, aisleMemory);
    return done.length ? [...groups, { aisle: { id: "done", name: t("completed"), emoji: "✓" }, items: done }] : groups;
  }, [section.kind, byAisle, topLevel, aisleMemory, t]);
  const staples = useMemo(
    () => (section.kind === "shopping" ? boughtStaples(Object.values(tasksById), section.id) : []),
    [tasksById, section.id, section.kind],
  );

  const sensors = useSensors(
    useSensor(PointerSensor, { activationConstraint: { distance: 5 } }),
    useSensor(TouchSensor, { activationConstraint: { delay: 150, tolerance: 8 } })
  );

  function handleDragEnd(event: DragEndEvent) {
    const { active, over } = event;
    if (!over || active.id === over.id) return;

    const ids = topLevel.map((n) => n.id);
    const fromIndex = ids.indexOf(String(active.id));
    const toIndex = ids.indexOf(String(over.id));
    if (fromIndex === -1 || toIndex === -1) return;

    const reordered = [...ids];
    reordered.splice(fromIndex, 1);
    reordered.splice(toIndex, 0, String(active.id));
    const newIndex = reordered.indexOf(String(active.id));
    const beforeId = newIndex > 0 ? reordered[newIndex - 1] : null;
    const afterId = newIndex < reordered.length - 1 ? reordered[newIndex + 1] : null;

    void reorderTask(String(active.id), section.id, null, beforeId, afterId);
  }

  return (
    <div className="flex flex-col gap-1">
      <QuickAddInput sectionId={section.id} sectionKind={section.kind} createdBy={actingMemberId} showScan={sectionTools(section).has("scan")} />

      {staples.length > 0 && (
        <Button
          variant="secondary"
          size="sm"
          className="self-start rounded-full"
          data-testid={`restock-staples-${section.id}`}
          onClick={() => {
            for (const task of staples)
              void updateTask(task.id, { is_completed: false, completed_at: null, completed_by: null });
          }}
        >
          <RotateCcw className="size-3.5" /> {t("restockStaples")} ({staples.length})
        </Button>
      )}

      {topLevel.length === 0 && <p className="py-8 text-center text-sm text-muted-foreground">{t("noTasksYet")}</p>}

      {section.kind === "shopping" && openCount >= 4 && (
        <button
          type="button"
          aria-pressed={byAisle}
          onClick={() => toggleByAisle(!byAisle)}
          className={`flex items-center gap-1.5 self-start rounded-full px-3 py-1 text-xs font-medium transition-colors ${byAisle ? "bg-emerald-500/15 text-emerald-700 dark:text-emerald-400" : "bg-muted text-muted-foreground"}`}
        >
          <LayoutGrid className="size-3.5" /> {t("groupByAisle")}
        </button>
      )}

      <DndContext sensors={sensors} collisionDetection={closestCenter} onDragEnd={handleDragEnd}>
        <SortableContext items={topLevel.map((n) => n.id)} strategy={verticalListSortingStrategy}>
          {grouped
            ? grouped.map((group) => (
                <div key={group.aisle.id} className="flex flex-col gap-1">
                  <h3 className="mt-2 text-xs font-semibold text-muted-foreground">{group.aisle.emoji} {group.aisle.name}</h3>
                  {group.items.map((node) => (
                    <TaskRow key={node.id} node={node} sectionKind={section.kind} onOpenEditor={setEditingTaskId} />
                  ))}
                </div>
              ))
            : topLevel.map((node) => (
                <TaskRow key={node.id} node={node} sectionKind={section.kind} onOpenEditor={setEditingTaskId} />
              ))}
        </SortableContext>
      </DndContext>

      <TaskEditorSheet taskId={editingTaskId} sectionKind={section.kind} onOpenChange={(open) => !open && setEditingTaskId(null)} />
    </div>
  );
}
