"use client";
import { useEffect, useState } from "react";
import { Button } from "@/components/ui/button";
import { useHealthStore } from "@/lib/health/store";
import { ExerciseDemo, ExerciseThumbnail } from "./exercise-demo";
import { exerciseCatalog } from "@/lib/health/exercises";
import {
  exerciseSchema,
  type HealthRow,
  type Payload,
  type PerformedExercise,
} from "@/lib/health/model";
import { useHealthText } from "@/lib/health/i18n";
import { bestBefore, exerciseKey, isPersonalRecord, suggestNext } from "@/lib/health/strength";
import { Panel, Field, SelectField, ErrorText } from "./shared";

export function SessionEditor({
  row,
  onClose,
}: {
  row: HealthRow<"workout_sessions">;
  onClose: () => void;
}) {
  const h = useHealthText();
  const owner = useHealthStore((s) => s.owner);
  const cacheKey = `kh-health-draft:${owner}:${row.id}`;
  const [draft] = useState(() => {
    try {
      const cached = JSON.parse(sessionStorage.getItem(cacheKey) ?? "null");
      if (cached?.version && cached?.data)
        return {
          version: cached.version as number,
          data: cached.data as Payload<"workout_sessions">,
        };
    } catch {
      /* Ignore an unreadable local draft. */
    }
    return { version: row.version, data: row.data };
  });
  const [session, setSession] = useState<Payload<"workout_sessions">>(
    draft.data,
  );
  const [addingExercise,setAddingExercise]=useState(false);
  const [exerciseQuery,setExerciseQuery]=useState("");
  const [activeExercise,setActiveExercise]=useState<string|null>(row.data.exercises[0]?.id??null);
  const [error, setError] = useState<string | null>(null),
    [busy, setBusy] = useState(false),
    [deadline, setDeadline] = useState<number | null>(null),
    [remaining, setRemaining] = useState(0);
  useEffect(() => {
    sessionStorage.setItem(
      cacheKey,
      JSON.stringify({ version: draft.version, data: session }),
    );
  }, [cacheKey, session, draft.version]);
  useEffect(() => {
    if (!deadline) return;
    const tick = () => {
      const left = Math.max(0, Math.ceil((deadline - Date.now()) / 1000));
      setRemaining(left);
      if (!left) setDeadline(null);
    };
    tick();
    const timer = setInterval(tick, 1000);
    return () => clearInterval(timer);
  }, [deadline]);
  const data = useHealthStore((s) => s.data);
  const prior = data.workout_sessions
    .filter(
      (s) =>
        s.id !== row.id &&
        s.data.status !== "cancelled" &&
        s.data.date <= row.data.date,
    )
    .sort((a, b) => b.data.startedAt.localeCompare(a.data.startedAt));
  function patchExercise(
    id: string,
    fn: (e: PerformedExercise) => PerformedExercise,
  ) {
    setSession((s) => ({
      ...s,
      exercises: s.exercises.map((e) => (e.id === id ? fn(e) : e)),
    }));
  }
  async function persist(status: Payload<"workout_sessions">["status"]) {
    setBusy(true);
    try {
      await useHealthStore.getState().save(
        "workout_sessions",
        {
          ...session,
          status,
          endedAt: status === "active" ? null : new Date().toISOString(),
        },
        { ...row, version: draft.version },
      );
      sessionStorage.removeItem(cacheKey);
      onClose();
    } catch (e) {
      setError(e instanceof Error ? e.message : "failed");
    } finally {
      setBusy(false);
    }
  }
  async function discard() {
    setBusy(true);
    try {
      await useHealthStore.getState().remove("workout_sessions",row);
      sessionStorage.removeItem(cacheKey);
      onClose();
    } catch (e) {
      setError(e instanceof Error ? e.message : "failed");
    } finally {
      setBusy(false);
    }
  }
  function addExercise(c?: (typeof exerciseCatalog)[number]) {
    const e = exerciseSchema.parse({
      id: crypto.randomUUID(),
      name: c?h(c.he,c.en):h("תרגיל נוסף", "Additional exercise"),
      catalogId:c?.catalogId,
      demoId:c&&"demoId" in c?c.demoId:undefined,
      kind:c?.kind??"strength",sets:1,
      ...(c&&"demoId" in c&&c.demoId==="Plank"?{reps:1,holdSeconds:30,holdSecondsMax:45}:{}),
    });
    setAddingExercise(false);
    setActiveExercise(e.id);
    setSession((s) => ({
      ...s,
      quick: false,
      exercises: [
        ...s.exercises,
        {
          ...e,
          skipped: false,
          performed: [
            {
              id: crypto.randomUUID(),
              reps: e.reps,
              seconds: e.holdSeconds,
              weight: 0,
              done: false,
              duration: 0,
              distance: 0,
            },
          ],
        },
      ],
    }));
  }
  return (
    <div className="workout-session"><Panel
      title={session.name}
      action={
        <Button variant="ghost" onClick={onClose}>
          {h("סגירה — טיוטה נשמרת", "Close — keep draft")}
        </Button>
      }
    >
      <div className="grid gap-4">
        <ErrorText error={error} />
        {session.programNotes?.includes("הקרנה")&&<details className="workout-personal-note"><summary>{h("דגשים אישיים", "Personal guidance")}</summary><p className="mt-2 text-sm leading-7">{h("כאבי גב עם הקרנה: אין לבצע תרגיל שמחמיר כאב או הקרנה. אם התסמינים עדיין קיימים, יש לפנות להערכה רפואית לפני חזרה לעומס.", "Back pain with radiating symptoms: stop exercises that worsen pain or radiation. Seek medical evaluation before loading if symptoms persist.")}</p></details>}
        <details className="workout-personal-note"><summary>{session.date} · {h("שינוי תאריך", "Change date")}</summary>
        <Field
          label={h("תאריך הביצוע", "Workout date")}
          type="date"
          value={session.date}
          onChange={(e) => setSession((s) => ({ ...s, date: e.target.value }))}
        />
        </details>
        {deadline && (
          <div
            role="timer"
            className="rounded-xl bg-primary/10 p-4 text-center text-2xl tabular-nums"
          >
            {Math.floor(remaining / 60)}:
            {String(remaining % 60).padStart(2, "0")}{" "}
            <Button variant="ghost" size="sm" onClick={() => setDeadline(null)}>
              {h("עצירה", "Stop")}
            </Button>
          </div>
        )}
        {session.exercises.map((e) => {
          const nextSet=e.performed.find(s=>!s.done)??e.performed.at(-1);
          const last = prior
            .flatMap((s) => s.data.exercises)
            .find((x) => x.name === e.name && !x.skipped);
          const key = exerciseKey(e);
          const lastSession = prior.find((s) => s.data.exercises.some((x) => exerciseKey(x) === key && !x.skipped));
          const suggestion = suggestNext(e, lastSession?.data.exercises.find((x) => exerciseKey(x) === key && !x.skipped), lastSession?.data.feedback);
          const previousBest = bestBefore(data.workout_sessions, key, row.id, row.data.startedAt);
          const openSets = e.performed.filter((set) => !set.done);
          return (
            <article key={e.id} className={`workout-exercise-card ${activeExercise===e.id?"is-open":""}`}>
              <button className="workout-exercise-heading" aria-expanded={activeExercise===e.id} onClick={()=>setActiveExercise(activeExercise===e.id?null:e.id)}>
                <ExerciseThumbnail exercise={e}/><span className="flex-1 text-start"><h3 className="font-semibold">{e.name}</h3><span className="block mt-1 text-xs text-muted-foreground">{e.performed.filter(s=>s.done).length}/{e.performed.length} {h("סטים", "sets")} · {e.holdSeconds ? `${nextSet?.seconds??e.holdSeconds}s` : `${nextSet?.reps??e.reps} ${h("חזרות","reps")} · ${e.loadUnknown&&!nextSet?.loadConfirmed?h("משקל פתוח","Set load"):`${nextSet?.weight??e.weight} kg`}`}</span></span><span aria-hidden="true">{activeExercise===e.id?"−":"+"}</span>
              </button>
              {activeExercise===e.id&&<div className="workout-exercise-body">
              <ExerciseDemo exercise={e}/>
              <details className="workout-exercise-options"><summary>{h("עריכת תרגיל והסרה", "Edit or remove exercise")}</summary>
              <Field
                label={h("תרגיל", "Exercise")}
                value={e.name}
                onChange={(x) =>
                  patchExercise(e.id, (v) => ({ ...v, name: x.target.value, demoId: undefined, catalogId: undefined }))
                }
              />
              <Button variant="destructive" size="sm" onClick={()=>{setSession(s=>({...s,exercises:s.exercises.filter(v=>v.id!==e.id)}));setActiveExercise(null)}}>{h("הסרת התרגיל מהאימון", "Remove exercise from workout")}</Button>
              {last && (
                <p className="mt-2 text-xs text-muted-foreground">
                  {h("בפעם הקודמת", "Last time")}:{" "}
                  {last.performed
                    .filter((s) => s.done)
                    .map((s) =>
                      e.holdSeconds ? `${s.seconds??e.holdSeconds}s` : e.kind === "strength"
                        ? `${s.reps} × ${s.weight} kg`
                        : `${s.duration} min / ${s.distance} km`,
                    )
                    .join(" · ") || "—"}
                </p>
              )}
              <label className="my-3 flex items-center gap-2 text-sm">
                <input
                  type="checkbox"
                  checked={e.skipped}
                  onChange={(x) =>
                    patchExercise(e.id, (v) => ({
                      ...v,
                      skipped: x.target.checked,
                    }))
                  }
                />
                {h("דילוג על התרגיל", "Skip exercise")}
              </label>
              </details>
              {!e.skipped && suggestion && openSets.length > 0 && (
                <div className="workout-suggestion mb-3 flex flex-wrap items-center justify-between gap-2 rounded-xl border border-primary/30 bg-primary/5 p-3 text-sm" role="note">
                  <div>
                    <p className="font-medium">
                      {h("הצעה להיום", "Today's suggestion")}: <span dir="ltr">{suggestion.reps} × {suggestion.weight} kg</span>
                    </p>
                    <p className="text-xs text-muted-foreground">
                      {suggestion.reason === "add_weight"
                        ? h("בפעם הקודמת הגעת לראש טווח החזרות — הגיע הזמן להוסיף משקל", "Last time you reached the top of the rep range — time to add weight")
                        : suggestion.reason === "add_rep"
                          ? h("אותו משקל, חזרה אחת יותר מהפעם הקודמת", "Same weight, one more rep than last time")
                          : suggestion.reason === "hold_pain"
                            ? h("דיווחת על כאב בפעם הקודמת — לא מעלים עומס", "You reported pain last time — no load increase")
                            : h("בפעם הקודמת חסרו חזרות — חוזרים על אותו יעד", "Some reps were missed last time — repeat the same target")}
                    </p>
                  </div>
                  <Button
                    size="sm"
                    variant="outline"
                    onClick={() =>
                      patchExercise(e.id, (v) => ({
                        ...v,
                        performed: v.performed.map((set) =>
                          set.done ? set : { ...set, reps: suggestion.reps, weight: suggestion.weight, loadConfirmed: true },
                        ),
                      }))
                    }
                  >
                    {h("החל על הסטים שנותרו", "Apply to remaining sets")}
                  </Button>
                </div>
              )}
              {!e.skipped &&
                e.performed.map((s, index) => (
                  <div
                    key={s.id}
                    className="workout-set-row mb-2 grid grid-cols-[auto_1fr_1fr_auto] items-end gap-2"
                  >
                    <span className="pb-2 text-sm">{index + 1}</span>
                    {(e.holdSeconds ? ([["seconds",h("שניות","Seconds")]] as const) : e.kind === "strength"
                      ? ([
                          ["reps", h("חזרות", "Reps")],
                          ["weight", h("ק״ג", "kg")],
                        ] as const)
                      : ([
                          ["duration", h("דקות", "Minutes")],
                          ["distance", h("ק״מ", "km")],
                        ] as const)
                    ).map(([key, label]) => (
                      <Field
                        key={key}
                        label={label}
                        type="number"
                        min={0}
                        step={key === "reps" ? 1 : 0.1}
                        value={key === "weight" && e.loadUnknown && !s.loadConfirmed ? "" : s[key] ?? e.holdSeconds ?? 0}
                        onChange={(x) =>
                          patchExercise(e.id, (v) => ({
                            ...v,
                            performed: v.performed.map((set) =>
                              set.id === s.id
                                ? { ...set, [key]: +x.target.value, ...(key === "weight" ? {loadConfirmed:!!x.target.value} : {}) }
                                : set,
                            ),
                          }))
                        }
                      />
                    ))}
                    <label className="flex min-h-10 items-center gap-1 text-xs">
                      <input
                        type="checkbox"
                        aria-label={`${h("בוצע סט", "Set done")} ${index + 1} ${e.name}`}
                        checked={s.done}
                        onChange={(x) => {
                          if(x.target.checked && e.loadUnknown && !s.loadConfirmed){setError("load_required");return;}
                          setError(null);
                          patchExercise(e.id, (v) => ({
                            ...v,
                            performed: v.performed.map((set) =>
                              set.id === s.id
                                ? { ...set, done: x.target.checked }
                                : set,
                            ),
                          }));
                          if (x.target.checked && e.rest)
                            setDeadline(Date.now() + e.rest * 1000);
                        }}
                      />
                      ✓
                      {s.done && e.kind === "strength" && !e.holdSeconds && isPersonalRecord(s.weight, s.reps, previousBest) && (
                        <span role="img" aria-label={h("שיא אישי", "Personal record")} title={h("שיא אישי", "Personal record")}>🏆</span>
                      )}
                    </label>
                  </div>
                ))}
              <div className="flex flex-wrap gap-2">
                <Button
                  variant="outline"
                  size="sm"
                  disabled={e.skipped}
                  onClick={() =>
                    patchExercise(e.id, (v) => ({
                      ...v,
                      performed: [
                        ...v.performed,
                        {
                          id: crypto.randomUUID(),
                          reps: e.reps,
                          weight: e.weight,
                          done: false,
                          seconds: e.holdSeconds,
                          duration: e.duration,
                          distance: e.distance,
                        },
                      ],
                    }))
                  }
                >
                  {h("הוספת סט", "Add set")}
                </Button>
                <Button
                  variant="ghost"
                  size="sm"
                  onClick={() => setDeadline(Date.now() + e.rest * 1000)}
                >
                  {h("מנוחה", "Rest")} {e.rest}s
                </Button>
              </div>
              </div>}
            </article>
          );
        })}
        {!session.quick && (
          <Button variant="outline" onClick={()=>setAddingExercise(v=>!v)}>
            {h("הוספת תרגיל לאימון", "Add exercise to workout")}
          </Button>
        )}
        {addingExercise&&<div className="workout-add-picker"><Field label={h("חיפוש תרגיל", "Find exercise")} value={exerciseQuery} onChange={event=>setExerciseQuery(event.target.value)}/><div className="mt-3 grid max-h-64 gap-2 overflow-y-auto">{exerciseCatalog.filter(c=>`${c.he} ${c.en}`.toLowerCase().includes(exerciseQuery.toLowerCase())).map(c=><button key={c.en} className="rounded-xl border p-3 text-start text-sm" onClick={()=>addExercise(c)}>{h(c.he,c.en)} <span className="float-end">＋</span></button>)}</div><Button variant="ghost" onClick={()=>addExercise()}>{h("תרגיל מותאם אישית", "Custom exercise")}</Button></div>}
        <fieldset className="grid gap-3 rounded-xl border p-4"><legend className="px-1 text-sm font-semibold">{h("איך היה האימון? (לשיפור ההמלצות)","How was your workout? (improves recommendations)")}</legend>
          <SelectField label={h("אנרגיה והתאוששות","Energy and readiness")} value={session.feedback?.energy??3} onChange={e=>setSession(s=>({...s,feedback:{energy:Number(e.target.value),rir:s.feedback?.rir??null,pain:s.feedback?.pain??false}}))}>{[1,2,3,4,5].map(n=><option key={n} value={n}>{n} / 5</option>)}</SelectField>
          <SelectField label={h("כמה חזרות עוד יכולת לבצע בסטים האחרונים?","Reps you could still do in the last sets (RIR)")} value={session.feedback?.rir??""} onChange={e=>setSession(s=>({...s,feedback:{energy:s.feedback?.energy??3,rir:e.target.value===""?null:Number(e.target.value),pain:s.feedback?.pain??false}}))}><option value="">{h("לא בטוח/ה","Not sure")}</option>{[0,1,2,3,4,5].map(n=><option key={n} value={n}>{n===5?"5+":n}</option>)}</SelectField>
          <label className="flex items-center gap-2 text-sm"><input type="checkbox" checked={session.feedback?.pain??false} onChange={e=>setSession(s=>({...s,feedback:{energy:s.feedback?.energy??3,rir:s.feedback?.rir??null,pain:e.target.checked}}))}/>{h("היה כאב באימון — לא להציע העלאת עומס","I experienced pain — do not suggest increasing load")}</label>
        </fieldset>
        <details className="workout-personal-note"><summary>{h("הערות ואפשרויות שמירה", "Notes & save options")}</summary>
        <Field
          label={h("הערות לאימון", "Workout notes")}
          value={session.notes}
          onChange={(e) => setSession((s) => ({ ...s, notes: e.target.value }))}
        />
        </details>
        <div className="workout-session-actions flex flex-wrap gap-2">
          <Button disabled={busy} onClick={() => void persist("completed")}>
            {h("סיום אימון", "Finish workout")}
          </Button>
          <Button
            variant="outline"
            disabled={busy}
            onClick={() => void persist("active")}
          >
            {h("שמירת התקדמות", "Save progress")}
          </Button>
          <details className="workout-extra-actions"><summary>{h("אפשרויות נוספות", "More options")}</summary>
          <Button
            variant="outline"
            disabled={busy}
            onClick={() => void persist("partial")}
          >
            {h("שמירה כחלקי", "Save partial")}
          </Button>
          <Button
            variant="ghost"
            disabled={busy}
            onClick={() => {
              if (window.confirm(h("לבטל ולמחוק את האימון מהתאריך הזה?", "Cancel and delete this workout from this date?")))
                void discard();
            }}
          >
            {h("ביטול ומחיקת אימון", "Cancel & delete workout")}
          </Button>
          </details>
        </div>
      </div>
    </Panel></div>
  );
}
