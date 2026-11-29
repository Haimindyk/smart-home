"use client";
import { useState } from "react";
import { Button } from "@/components/ui/button";
import { useHealthStore } from "@/lib/health/store";
import demos from "@/lib/health/exercise-demos.json";
import { ExerciseDemo, ExerciseThumbnail, resolveExerciseDemo } from "./exercise-demo";
import { exerciseCatalog } from "@/lib/health/exercises";
import {
  exerciseSchema,
  type Exercise,
  type HealthRow,
  type Payload,
} from "@/lib/health/model";
import { useHealthText } from "@/lib/health/i18n";
import { Panel, Field, SelectField, ErrorText } from "./shared";
const daysHe = ["א׳", "ב׳", "ג׳", "ד׳", "ה׳", "ו׳", "ש׳"],
  daysEn = ["Sun", "Mon", "Tue", "Wed", "Thu", "Fri", "Sat"];

export function PlanEditor({
  existing,
  initialExerciseId,
  onClose,
}: {
  existing: HealthRow<"workout_plans"> | null;
  initialExerciseId?: string|null;
  onClose: () => void;
}) {
  const h = useHealthText();
  const [plan, setPlan] = useState<Payload<"workout_plans">>(
    existing?.data ?? { name: "", exercises: [], days: [], archived: false },
  );
  const [activePlanExercise,setActivePlanExercise]=useState<string|null>(initialExerciseId??existing?.data.exercises[0]?.id??null);
  const [error, setError] = useState<string | null>(null),
    [busy, setBusy] = useState(false);
  function add(c?: (typeof exerciseCatalog)[number]) {
    const exercise=exerciseSchema.parse({id:crypto.randomUUID(),name:c?h(c.he,c.en):h("תרגיל אישי","Custom exercise"),catalogId:c?.catalogId,demoId:c&&"demoId" in c?c.demoId:undefined,muscle:c?.muscle??"",equipment:c?.equipment??"",kind:c?.kind??"strength",...(c&&"demoId" in c&&c.demoId==="Plank"?{reps:1,holdSeconds:30,holdSecondsMax:45}:{})});
    setPlan(p=>({...p,exercises:[...p.exercises,exercise]}));
    setActivePlanExercise(exercise.id);
  }
  function patch(id: string, values: Partial<Exercise>) {
    setPlan((p) => ({
      ...p,
      exercises: p.exercises.map((e) =>
        e.id === id ? { ...e, ...values } : e,
      ),
    }));
  }
  function move(index: number, offset: number) {
    setPlan((p) => {
      const list = [...p.exercises];
      const target = index + offset;
      if (target < 0 || target >= list.length) return p;
      [list[index], list[target]] = [list[target], list[index]];
      return { ...p, exercises: list };
    });
  }
  async function persist(archive = false) {
    setBusy(true);
    try {
      await useHealthStore
        .getState()
        .save(
          "workout_plans",
          { ...plan, archived: archive },
          existing?.id ? existing : undefined,
        );
      onClose();
    } catch (e) {
      setError(e instanceof Error ? e.message : "failed");
    } finally {
      setBusy(false);
    }
  }
  return (
    <Panel
      title={h("בניית תכנית", "Plan builder")}
      action={
        <Button variant="ghost" onClick={onClose}>
          {h("סגירה", "Close")}
        </Button>
      }
    >
      <div className="grid gap-4">
        <ErrorText error={error} />
        <details className="workout-personal-note"><summary>{h("הנחיות ותזמון", "Instructions & schedule")}</summary><label className="mt-3 grid gap-2 text-sm">{h("הנחיות התכנית", "Program instructions")}<textarea className="w-full rounded-2xl border bg-background p-3 leading-7" rows={5} value={plan.notes??""} onChange={e=>setPlan(p=>({...p,notes:e.target.value}))}/></label>
        <fieldset>
          <legend className="mb-2 text-sm text-muted-foreground">
            {h("ימים מתוכננים", "Scheduled days")}
          </legend>
          <div className="flex flex-wrap gap-3">
            {daysHe.map((day, i) => (
              <label key={i} className="flex items-center gap-1.5 text-sm">
                <input
                  type="checkbox"
                  checked={plan.days.includes(i)}
                  onChange={(e) =>
                    setPlan((p) => ({
                      ...p,
                      days: e.target.checked
                        ? [...p.days, i]
                        : p.days.filter((d) => d !== i),
                    }))
                  }
                />
                {h(day, daysEn[i])}
              </label>
            ))}
          </div>
        </fieldset></details>
        <Field
          label={h("שם התכנית", "Plan name")}
          value={plan.name}
          onChange={(e) => setPlan((p) => ({ ...p, name: e.target.value }))}
        />

        <details>
          <summary>{h("קטלוג תרגילים", "Exercise catalog")}</summary>
          <div className="mt-3 flex flex-wrap gap-2">
            {exerciseCatalog.map((c) => (
              <Button
                key={c.en}
                variant="outline"
                size="sm"
                onClick={() => add(c)}
              >
                {h(c.he, c.en)}
              </Button>
            ))}
          </div>
        </details>
        <Button variant="outline" onClick={() => add()}>
          {h("הוספת תרגיל אישי", "Add custom exercise")}
        </Button>
        {plan.exercises.map((e, index) => (
          <article key={e.id} className="workout-exercise-card">
            <button className="workout-exercise-heading" aria-expanded={activePlanExercise===e.id} onClick={()=>setActivePlanExercise(activePlanExercise===e.id?null:e.id)}><ExerciseThumbnail exercise={e}/><span className="flex-1 text-start font-semibold">{e.name}<small className="mt-1 block text-xs font-normal text-muted-foreground">{e.sets} × {e.holdSeconds?`${e.holdSeconds}s`:e.reps} · {e.loadUnknown?h("משקל פתוח", "Set load"):`${e.weight} kg`}</small></span><span>{activePlanExercise===e.id?"−":"+"}</span></button>
            {activePlanExercise===e.id&&<div className="workout-exercise-body grid gap-3">
            <div className="flex flex-wrap gap-2">
              <Button
                size="sm"
                variant="ghost"
                disabled={index === 0}
                aria-label={h("הזזת תרגיל למעלה", "Move exercise up")}
                onClick={() => move(index, -1)}
              >
                ↑
              </Button>
              <Button
                size="sm"
                variant="ghost"
                disabled={index === plan.exercises.length - 1}
                aria-label={h("הזזת תרגיל למטה", "Move exercise down")}
                onClick={() => move(index, 1)}
              >
                ↓
              </Button>
              <Button
                size="sm"
                variant="ghost"
                onClick={() =>
                  setPlan((p) => ({
                    ...p,
                    exercises: p.exercises.filter((x) => x.id !== e.id),
                  }))
                }
              >
                {h("הסרה", "Remove")}
              </Button>
            </div>
            <ExerciseDemo exercise={e}/>
            <SelectField label={h("המחשה לתרגיל", "Exercise demonstration")} value={resolveExerciseDemo(e)?.id??""} onChange={event=>patch(e.id,{demoId:event.target.value||undefined})}><option value="">{h("בחירה אוטומטית לפי שם", "Automatic by name")}</option>{demos.map(d=><option key={d.id} value={d.id}>{h(d.he,d.en)}</option>)}</SelectField>
            <Field
              label={h("שם התרגיל", "Exercise name")}
              value={e.name}
              onChange={(x) => patch(e.id, { name: x.target.value, demoId: undefined, catalogId: undefined })}
            />
            <div className="grid grid-cols-2 gap-3">
              <Field
                label={h("קבוצת שרירים", "Muscle group")}
                value={e.muscle}
                onChange={(x) => patch(e.id, { muscle: x.target.value })}
              />
              <Field
                label={h("ציוד", "Equipment")}
                value={e.equipment}
                onChange={(x) => patch(e.id, { equipment: x.target.value })}
              />
              <SelectField
                label={h("סוג", "Type")}
                value={e.kind}
                onChange={(x) =>
                  patch(e.id, { kind: x.target.value as Exercise["kind"] })
                }
              >
                <option value="strength">{h("כוח", "Strength")}</option>
                <option value="cardio">{h("אירובי", "Cardio")}</option>
              </SelectField>
              <Field
                label={h("סטים", "Sets")}
                type="number"
                min={1}
                max={30}
                value={e.sets}
                onChange={(x) => patch(e.id, { sets: +x.target.value })}
              />
              {(e.holdSeconds ? ([["holdSeconds",h("משך בשניות","Duration (seconds)")]] as const) : e.kind === "strength"
                ? ([
                    ["reps", h("חזרות", "Reps")],
                    ["weight", h("משקל בק״ג", "Weight (kg)")],
                  ] as const)
                : ([
                    ["duration", h("משך בדקות", "Duration (min)")],
                    ["distance", h("מרחק בק״מ", "Distance (km)")],
                  ] as const)
              ).map(([key, label]) => (
                <Field
                  key={key}
                  label={label}
                  type="number"
                  min={0}
                  step={key === "reps" ? 1 : 0.1}
                  value={key === "weight" && e.loadUnknown ? "" : e[key]}
                  onChange={(x) => patch(e.id, { [key]: +x.target.value, ...(key === "weight" ? {loadUnknown: !x.target.value, weightMax: undefined} : {}) })}
                />
              ))}
              {e.repMax!==undefined && <Field label={h("חזרות עד", "Maximum reps")} type="number" min={e.reps} value={e.repMax} onChange={x=>patch(e.id,{repMax:+x.target.value})}/>}
              {e.weightMax!==undefined && <Field label={h("משקל עד", "Maximum load")} type="number" min={e.weight} step="0.5" value={e.weightMax} onChange={x=>patch(e.id,{weightMax:+x.target.value})}/>}
              {e.holdSecondsMax!==undefined && <Field label={h("משך מרבי בשניות", "Maximum seconds")} type="number" min={e.holdSeconds} value={e.holdSecondsMax} onChange={x=>patch(e.id,{holdSecondsMax:+x.target.value})}/>}
              <Field
                label={h("מנוחה בשניות", "Rest (seconds)")}
                type="number"
                min={0}
                max={1800}
                value={e.rest}
                onChange={(x) => patch(e.id, { rest: +x.target.value })}
              />
            </div>
            <Field
              label={h("הערות", "Notes")}
              value={e.notes}
              onChange={(x) => patch(e.id, { notes: x.target.value })}
            />
            </div>}
          </article>
        ))}
        <div className="flex flex-wrap gap-2">
          <Button
            disabled={busy || !plan.name || !plan.exercises.length}
            onClick={() => void persist()}
          >
            {h("שמירת תכנית", "Save plan")}
          </Button>
          {existing?.id && (
            <Button
              variant="outline"
              disabled={busy}
              onClick={() => void persist(true)}
            >
              {h("העברה לארכיון", "Archive plan")}
            </Button>
          )}
        </div>
      </div>
    </Panel>
  );
}
