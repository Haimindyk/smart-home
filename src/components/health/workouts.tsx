"use client";
import { useEffect, useRef, useState } from "react";
import { HealthSheet } from "./health-sheet";
import { AiTrainer } from "./ai-trainer";
import { isPlanScheduled } from "../../../supabase/functions/_shared/wellness-core";
import { Button } from "@/components/ui/button";
import { useHealthStore } from "@/lib/health/store";
import { ExerciseThumbnail } from "./exercise-demo";
import { workoutVolume } from "@/lib/health/calculations";
import {
  type HealthRow,
  type PerformedExercise,
} from "@/lib/health/model";
import { useHealthText } from "@/lib/health/i18n";
import { PlanEditor } from "./plan-editor";
import { SessionEditor } from "./session-editor";
import { Panel, Empty, ErrorText, Disclosure, round } from "./shared";
const daysHe = ["א׳", "ב׳", "ג׳", "ד׳", "ה׳", "ו׳", "ש׳"],
  daysEn = ["Sun", "Mon", "Tue", "Wed", "Thu", "Fri", "Sat"];
function planDayNumber(name:string) {
  const match=name.match(/(?:יום|day)\s*(\d+)/i);
  return match ? Number(match[1]) : Number.POSITIVE_INFINITY;
}
function planTitle(name:string) {
  return name.replace(/^\s*(?:יום|day)\s*\d+\s*[–—-]?\s*/i,"").trim()||name;
}
export function Workouts({
  date,
  onFocusChange,
}: {
  date: string;
  onFocusChange?: (focused:boolean)=>void;
}) {
  const h = useHealthText();
  const data = useHealthStore((s) => s.data),
    save = useHealthStore((s) => s.save);
  const starting = useRef(false);
  const [editing, setEditing] = useState<HealthRow<"workout_plans"> | null>(
      null,
    ),
    [planEditor, setPlanEditor] = useState(false),
    [session, setSession] = useState<HealthRow<"workout_sessions"> | null>(
      null,
    ),
    [selectedPlanId,setSelectedPlanId]=useState<string|null>(null),
    [editingExerciseId,setEditingExerciseId]=useState<string|null>(null),
    [error, setError] = useState<string | null>(null);
  const focused=!!session||planEditor||!!selectedPlanId;
  useEffect(()=>{onFocusChange?.(focused);if(focused)window.scrollTo(0,0);return()=>onFocusChange?.(false)},[focused,onFocusChange]);
  const plans = data.workout_plans.filter((p) => !p.data.archived).sort((a,b)=>planDayNumber(a.data.name)-planDayNumber(b.data.name)||a.data.name.localeCompare(b.data.name,undefined,{numeric:true}));
  const selectedPlan=plans.find(p=>p.id===selectedPlanId)??null;
  const sessions = data.workout_sessions.filter((s) => s.data.date === date && s.data.status!=="cancelled");
  async function start(plan: HealthRow<"workout_plans">, quick = false) {
    // A double click must not create two sessions for the same plan.
    if (starting.current) return;
    starting.current = true;
    try {
      const now = new Date().toISOString();
      const exercises: PerformedExercise[] = quick
        ? []
        : plan.data.exercises.map((e) => ({
            ...e,
            skipped: false,
            performed: Array.from({ length: e.sets }, () => ({
              id: crypto.randomUUID(),
              reps: e.reps,
              weight: e.weight,
              done: false,
              seconds: e.holdSeconds,
              duration: e.duration,
              distance: e.distance,
            })),
          }));
      const row = await save("workout_sessions", {
        date,
        planId: plan.id,
        programNotes: plan.data.notes,
        name: plan.data.name,
        status: quick ? "completed" : "active",
        quick,
        startedAt: now,
        endedAt: quick ? now : null,
        notes: "",
        exercises,
      });
      if (!quick) setSession(row);
    } catch (e) {
      setError(e instanceof Error ? e.message : "failed");
    } finally {
      starting.current = false;
    }
  }
  if(session) return <SessionEditor key={session.id} row={session} onClose={()=>setSession(null)}/>;
  if(planEditor) return <HealthSheet title={editing ? h("עריכת תוכנית", "Edit plan") : h("תוכנית חדשה", "New plan")} onClose={()=>setPlanEditor(false)}><PlanEditor key={editing?.id||editing?.data.name||"new"} existing={editing} initialExerciseId={editingExerciseId} onClose={()=>setPlanEditor(false)}/></HealthSheet>;
  if(selectedPlan) return <PlanDayView plan={selectedPlan} dayNumber={planDayNumber(selectedPlan.data.name)} onClose={()=>setSelectedPlanId(null)} onStart={()=>void start(selectedPlan)} onEdit={exerciseId=>{setEditing(selectedPlan);setEditingExerciseId(exerciseId??null);setPlanEditor(true)}}/>;
  // Finished workouts, newest first: the log a finished workout lands in.
  const history = data.workout_sessions
    .filter((w) => !w.deleted_at && (w.data.status === "completed" || w.data.status === "partial"))
    .toSorted((a, b) => b.data.startedAt.localeCompare(a.data.startedAt))
    .slice(0, 30);
  return (
    <div className="grid gap-5">
      <ErrorText error={error} />
      <AiTrainer date={date}/>
      <Panel
        title={h("התכניות שלי", "My plans")}
        action={
          <Button
            onClick={() => {
              setEditing(null);
              setEditingExerciseId(null);
              setPlanEditor(true);
            }}
          >
            {h("תכנית חדשה", "New plan")}
          </Button>
        }
      >
        {plans.length === 0 ? (
          <Empty>
            {h(
              "בנו תכנית ראשונה כדי להתחיל",
              "Create your first plan to get started",
            )}
          </Empty>
        ) : (
          <div className="workout-plan-grid">
            {plans.map((p) => (
              <article key={p.id} className="workout-plan-tile">
                <button className="workout-day-open" onClick={()=>setSelectedPlanId(p.id)} aria-label={`${h("פתיחת", "Open")} ${p.data.name}`}>
                <ExerciseThumbnail exercise={p.data.exercises[0]}/>
                <span className="workout-day-copy">
                  <strong>{Number.isFinite(planDayNumber(p.data.name))?h(`יום ${planDayNumber(p.data.name)}`,`Day ${planDayNumber(p.data.name)}`):p.data.name}</strong>
                  <span>{planTitle(p.data.name)}</span>
                </span>
                  {isPlanScheduled(p.data,date) && (
                    <span className="rounded-full bg-primary/10 px-2 py-1 text-xs">
                      {h("בתכנון היום", "Scheduled today")}
                    </span>
                  )}
                </button>
                <p className="mt-1 text-sm text-muted-foreground">
                  {p.data.exercises.length} {h("תרגילים", "exercises")} ·{" "}
                  {p.data.days.map((d) => h(daysHe[d], daysEn[d])).join(" · ")}
                </p>
                <div className="mt-3 flex flex-wrap gap-2">
                  <Button size="sm" onClick={() => void start(p)}>
                    {h("התחלת אימון", "Start workout")}
                  </Button>
                  <Button
                    size="sm"
                    variant="ghost"
                    onClick={() => {
                      setEditing(p);
                      setEditingExerciseId(null);
                      setPlanEditor(true);
                    }}
                  >
                    {h("עריכת תכנית", "Edit plan")}
                  </Button>
                  <details className="workout-tile-more"><summary>{h("עוד", "More")}</summary>
                  <Button
                    size="sm"
                    variant="outline"
                    onClick={() => void start(p, true)}
                  >
                    {h("בוצע בתאריך", "Mark done on date")}
                  </Button>
                  <Button
                    size="sm"
                    variant="ghost"
                    onClick={() => {
                      setEditing({
                        ...p,
                        id: "",
                        version: 0,
                        data: {
                          ...p.data,
                          name: `${p.data.name} (${h("עותק", "copy")})`,
                        },
                      });
                      setPlanEditor(true);
                    }}
                  >
                    {h("שכפול", "Duplicate")}
                  </Button>
                  </details>
                </div>
              </article>
            ))}
          </div>
        )}
        {data.workout_plans.some((p) => p.data.archived) && (
          <details className="mt-4 text-sm">
            <summary>{h("ארכיון תכניות", "Archived plans")}</summary>
            {data.workout_plans
              .filter((p) => p.data.archived)
              .map((p) => (
                <div
                  className="mt-2 flex items-center justify-between"
                  key={p.id}
                >
                  <span>{p.data.name}</span>
                  <Button
                    variant="ghost"
                    size="sm"
                    onClick={() =>
                      void save(
                        "workout_plans",
                        { ...p.data, archived: false },
                        p,
                      ).catch(() => setError("failed"))
                    }
                  >
                    {h("שחזור", "Restore")}
                  </Button>
                </div>
              ))}
          </details>
        )}
      </Panel>
      <Panel title={h("אימונים בתאריך שנבחר", "Workouts on selected date")}>
        {sessions.length === 0 ? (
          <Empty>
            {h("אין אימון רשום בתאריך הזה", "No workouts logged on this date")}
          </Empty>
        ) : (
          sessions.map((s) => (
            <article key={s.id} className="mb-3 rounded-xl border p-3">
              <div className="flex items-center justify-between gap-2">
                <div>
                  <h3 className="font-semibold">{s.data.name}</h3>
                  <p className="mt-1 text-sm text-muted-foreground">
                    {
                      {
                        active: h("פעיל", "Active"),
                        partial: h("חלקי", "Partial"),
                        completed: h("הושלם", "Completed"),
                        cancelled: h("בוטל", "Cancelled"),
                      }[s.data.status]
                    }{" "}
                    ·{" "}
                    {s.data.appleHealth
                      ? `Apple Health · ${round(s.data.appleHealth.durationSeconds / 60)} ${h("דק׳", "min")}`
                      : s.data.quick
                        ? h("תיעוד מהיר ללא סטים", "Quick log without sets")
                        : `${round(workoutVolume(s.data.exercises))} kg · ${h("נפח", "volume")}`}
                  </p>
                </div>
                <Button
                  variant="outline"
                  size="sm"
                  onClick={() => setSession(s)}
                >
                  {h("פתיחה", "Open")}
                </Button>
              </div>
            </article>
          ))
        )}
      </Panel>
      {history.length > 0 && (
        <Disclosure title={h("היסטוריית אימונים", "Workout history")} value={String(history.length)}>
          <ul className="grid gap-2">
            {history.map((s) => (
              <li key={s.id} className="flex items-center justify-between gap-2 rounded-xl border p-3">
                <div>
                  <p className="font-semibold">{s.data.name}</p>
                  <p className="text-xs text-muted-foreground">
                    {new Intl.DateTimeFormat(h("he-IL", "en-GB"), { day: "numeric", month: "short", year: "numeric" }).format(new Date(`${s.data.date}T12:00:00`))}
                    {" · "}
                    {s.data.status === "partial" ? h("חלקי", "Partial") : h("הושלם", "Completed")}
                    {" · "}
                    {s.data.appleHealth
                      ? `Apple Health · ${round(s.data.appleHealth.durationSeconds / 60)} ${h("דק׳", "min")}`
                      : `${round(workoutVolume(s.data.exercises))} kg`}
                  </p>
                </div>
                <Button variant="outline" size="sm" onClick={() => setSession(s)}>
                  {h("פתיחה", "Open")}
                </Button>
              </li>
            ))}
          </ul>
        </Disclosure>
      )}
    </div>
  );
}
function PlanDayView({plan,dayNumber,onClose,onStart,onEdit}:{
  plan:HealthRow<"workout_plans">;
  dayNumber:number;
  onClose:()=>void;
  onStart:()=>void;
  onEdit:(exerciseId?:string)=>void;
}) {
  const h=useHealthText();
  const dayLabel=Number.isFinite(dayNumber)?h(`יום ${dayNumber}`,`Day ${dayNumber}`):plan.data.name;
  return <div className="workout-day-view"><Panel title={dayLabel} action={<Button variant="ghost" onClick={onClose}>{h("חזרה","Back")}</Button>}>
    <div className="workout-day-title">
      <div><p>{planTitle(plan.data.name)}</p><span>{plan.data.exercises.length} {h("תרגילים","exercises")}</span></div>
      <Button variant="outline" onClick={()=>onEdit()}>{h("עריכת היום","Edit day")}</Button>
    </div>
    <div className="workout-day-exercises">
      {plan.data.exercises.map((exercise,index)=><article key={exercise.id} className="workout-day-exercise">
        <span className="workout-day-index">{index+1}</span>
        <ExerciseThumbnail exercise={exercise}/>
        <div><h3>{exercise.name}</h3><p>{exercise.sets} × {exercise.holdSeconds?`${exercise.holdSeconds}${exercise.holdSecondsMax?`–${exercise.holdSecondsMax}`:""} ${h("שניות","sec")}`:`${exercise.reps}${exercise.repMax?`–${exercise.repMax}`:""} ${h("חזרות","reps")}`} {exercise.kind==="strength"&&!exercise.holdSeconds&&<>· {exercise.loadUnknown?h("משקל פתוח","Set load"):`${exercise.weight}${exercise.weightMax?`–${exercise.weightMax}`:""} kg`}</>}</p>{exercise.muscle&&<small>{exercise.muscle}</small>}</div>
        <button className="workout-exercise-edit" onClick={()=>onEdit(exercise.id)} aria-label={`${h("עריכת", "Edit")} ${exercise.name}`}>✎</button>
      </article>)}
    </div>
    {plan.data.notes&&<details className="workout-personal-note"><summary>{h("הנחיות התכנית","Program guidance")}</summary><p className="mt-3 whitespace-pre-wrap leading-7">{plan.data.notes}</p></details>}
    <Button className="workout-day-start" onClick={onStart}>{h("התחלת האימון","Start workout")}</Button>
  </Panel></div>;
}
