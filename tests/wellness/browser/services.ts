import tahiniSearch from "../fixtures/off-tahini-search.json";
import { searchFoodNames } from "../../../supabase/functions/_shared/food-search";
import { prepareImage } from "../../../src/lib/health/api";
import { applyFoodCorrection } from "../../../supabase/functions/_shared/wellness-food-correction";
import { nutritionTrainingItems } from "../../../supabase/functions/_shared/training-measurements";
import { useLocaleStore } from "../../../src/lib/i18n/store";
import { localDate, dateRange } from "../../../src/lib/health/calculations";
import { create } from "zustand";
import { profileSchema, payloadSchemas } from "../../../src/lib/health/model";
import {
  makeProgram,
  parsePreferences,
} from "../../../supabase/functions/_shared/wellness-core";
const calls: { action: string; table?: string; diary?: boolean; requestId?: unknown; description?: unknown; imagePath?: unknown }[] = [];
const trainingExamples: unknown[] = [];
useLocaleStore.getState().setLocale(document.documentElement.lang === "he" ? "he" : "en");
const profile = {
  id: crypto.randomUUID(),
  version: 1,
  data: profileSchema.parse({
    birthDate: new URLSearchParams(location.search).has("minor")
      ? "2015-01-01"
      : "1990-01-01",
    aiProviderConsent: true,
    aiGoogleMealConsent: true,
    aiGoogleCoachConsent: true,
    nutritionEnabled: true,
    workoutsEnabled: true,
  }),
};
const data: Record<string, unknown[]> = {
  health_profiles: [profile],
  workout_plans: [],
  workout_sessions: [],
  meals: [
    {
      id: "00000000-0000-4000-8000-000000000001",
      version: 1,
      data: {
        date: "2026-11-03",
        name: "Training fixture meal",
        kind: "lunch",
        items: [
          {
            id: crypto.randomUUID(),
            quantity: 100,
            food: {
              id: "apple",
              name: "Synthetic apple",
              source: "manual",
              basis: "g",
              per100: { kcal: 50, protein: 0, carbs: 12, fat: 0 },
            },
          },
        ],
        imagePath: null,
      },
    },
  ],
  water_logs: [],
  body_measurements: [],
  weight_logs: [],
  nutrition_goals: [],
  personal_foods: [],
  recipes: [],
};
export const useHealthStore = create(() => ({
  owner: "11111111-1111-4111-8111-111111111111",
  loading: false,
  error: null,
  conflict: null,
  boot: async () => {},
  flush: async () => {},
  reset: async () => {},
  resolveConflict: async () => {},
  pending: 0,
  data,
  save: async (
    table: string,
    value: unknown,
    existing?: { id: string; version: number },
    id?: string,
  ) => {
    calls.push({ action: "save", table });
    if (table === "meals") {
      payloadSchemas.meals.parse(value);
      if (
        new URLSearchParams(location.search).has("save-retry") &&
        calls.filter((c) => c.table === "meals").length === 1
      )
        throw new Error("indexeddb_failed");
    }
    const row = {
      id: existing?.id ?? id ?? crypto.randomUUID(),
      owner_user_id: useHealthStore.getState().owner,
      version: (existing?.version ?? 0) + 1,
      data: value,
    };
    useHealthStore.setState((s) => ({
      data: {
        ...s.data,
        [table]: [
          ...s.data[table].filter(
            (r: unknown) => (r as { id: string }).id !== row.id,
          ),
          row,
        ],
      },
    }));
    if (table === "meals" && new URLSearchParams(location.search).has("portion-cache-failure")) {
      await new Promise((r) => setTimeout(r, 400));
      throw new Error("cache_failed_after_queue");
    }
    return row;
  },
  remove: async () => {},
  refresh: async () => {},
}));
export const useHealthText = () => (he: string, en: string) =>
  document.documentElement.lang === "he" ? he : en;
export const lookupFood = async (
  _query: string,
  barcode?: string,
  labelOnly?: boolean,
) => {
  calls.push({ action: labelOnly ? "label-lookup" : "food-lookup" });
  if (!barcode && ["טחינה","tahini"].includes(_query.trim())) return searchFoodNames(_query,[],async input=>{const url=new URL(String(input));return Response.json(url.hostname==="search.openfoodfacts.org"?{hits:tahiniSearch.products.map(p=>({code:p.code}))}:{status:1,product:tahiniSearch.products.find(p=>url.pathname.includes(p.code))})});
  return barcode === "12345678"
    ? {
        foods: [
          {
            id: "off:12345678",
            name: "Synthetic packaged food",
            barcode,
            basis: "g",
            source: "openfoodfacts",
            per100: {
              kcal: 250,
              protein: 10,
              carbs: 30,
              fat: 10,
              fiber: null,
              sugar: null,
              saturatedFat: null,
              sodium: 400,
            },
          },
        ],
      }
    : { foods: [], needsLabel: true, name: "" };
};
export const uploadMealImage = async () => {
  calls.push({ action: "upload_photo" });
  if (new URLSearchParams(location.search).has("photo-progress"))
    await new Promise((r) => setTimeout(r, 350));
  return `${useHealthStore.getState().owner}/test.jpg`;
};
// A chainable stand-in for supabase-js table queries: every filter returns the query, and awaiting it gives no rows.
const emptyQuery = (): Record<string, unknown> => {
  const query: Record<string, unknown> = {};
  for (const name of ["select", "eq", "neq", "gte", "lte", "in", "is", "order", "limit", "single", "maybeSingle", "insert", "update", "delete", "upsert"])
    query[name] = () => query;
  query.then = (resolve: (value: { data: unknown[]; error: null }) => unknown) => Promise.resolve({ data: [], error: null }).then(resolve);
  return query;
};
export const createClient = () => ({
  from: () => emptyQuery(),
  rpc: async () => ({ data: null, error: { message: "not available in the synthetic browser test" } }),
  storage: {
    from: () => ({
      createSignedUrl: async () => ({ data: { signedUrl: "" } }),
    }),
  },
});
const storedChat = JSON.parse(localStorage.getItem("synthetic-chat") ?? "null");
let chatGeneration = storedChat?.generation ?? crypto.randomUUID(),
  chatUsed = storedChat?.used ?? 0,
  chatTurns: {
    id: string;
    user_text: string;
    answer: unknown;
    shared_diary: boolean;
    created_at: string;
  }[] = storedChat?.turns ?? [];
function persistChat() {
  localStorage.setItem(
    "synthetic-chat",
    JSON.stringify({
      generation: chatGeneration,
      used: chatUsed,
      turns: chatTurns,
    }),
  );
}
let consent = false,
  contributions = 0;
export async function healthFunction(
  name: string,
  input: Record<string, unknown>,
) {
  calls.push({
    action: String(input.action),
    ...(input.action === "nutrition" ? { requestId: input.requestId, description: input.description, imagePath: input.imagePath } : {}),
    ...(name === "wellness-chat"
      ? { diary: input.includeDiary as boolean }
      : {}),
  });
  if (name === "wellness-chat") {
    if (input.action === "state")
      return {
        generation: chatGeneration,
        version: chatTurns.length,
        used: chatUsed,
        limit: 40,
        available: true,
        turns: chatTurns,
        resetAt: new Date().toISOString(),
      };
    if (input.action === "clear") {
      chatTurns = [];
      chatGeneration = crypto.randomUUID();
      persistChat();
      return { ok: true };
    }
    if (input.action === "send") {
      chatUsed++;
      const answer = {
        reply:
          "בדקו את הכמויות הרשומות. <script>window.chatInjected=true</script>",
        exerciseIds: ["Push_Up"],
        followUps: ["איך לחלק חלבון?"],
        topic: "nutrition",
      };
      chatTurns.push({
        id: String(input.requestId),
        user_text: String(input.message),
        answer,
        shared_diary: input.includeDiary === true,
        created_at: new Date().toISOString(),
      });
      persistChat();
      return {
        id: input.requestId,
        answer,
        version: chatTurns.length,
        generation: chatGeneration,
      };
    }
  }
  if (name === "wellness-training") {
    if (input.action === "status")
      return { enabled: consent, count: contributions, measurementVersion: 1 };
    if (input.action === "consent") {
      consent = Boolean(input.enabled);
      if (!consent) { contributions = 0; trainingExamples.length = 0; }
      return { ok: true };
    }
    if (input.action === "submit") {
      if (!consent || input.confirmShare !== true)
        throw new Error("training_consent_required");
      if (String(input.task).startsWith("nutrition_")) {
        const row = useHealthStore.getState().data.meals.find((m) => (m as {id:string}).id === input.sourceId) as {version:number;data:{items:Parameters<typeof nutritionTrainingItems>[0]}};
        if (input.weighed === true && (input.measurementVersion !== 1 || row.version !== input.sourceVersion)) throw new Error("training_source_changed");
        trainingExamples.push({ label_quality: input.weighed === true ? "weighed" : "user_corrected", ...(input.weighed === true ? { measurement_provenance: { version: 1, method: "user_reported_grams", source_version: row.version } } : {}), items: nutritionTrainingItems(row.data.items, input.weighed === true, input.measurements) });
      }
      contributions++;
      return { id: "fixture", reviewed: false };
    }
    return { examples: [] };
  }
  if (input.action === "capabilities") {
    if (
      new URLSearchParams(location.search).has("capability-retry") &&
      calls.filter((c) => c.action === "capabilities").length === 1
    )
      return { available: false, serviceReady: true };
    return {
      available: !new URLSearchParams(location.search).has("ai-off"),
      serviceReady: true,
    };
  }
  if (input.action === "program")
    return {
      ...makeProgram(
        {
          message: "תוכנית אישית לבדיקה",
          plans: [
            {
              name: "Full Body",
              exercises: [
                "Bodyweight_Squat",
                "Glute_Bridge",
                "Push_Up",
                "Dumbbell_Row",
                "Plank",
              ].map((catalogId) => ({
                catalogId,
                sets: 2,
                reps: 10,
                rest: 60,
              })),
            },
          ],
        },
        parsePreferences(input.preferences),
        String(input.date),
      ),
      requestId: input.requestId,
    };
  if (input.action === "correct_meal") {
    if (new URLSearchParams(location.search).has("correction-error")) throw new Error("provider_failed");
    const row = useHealthStore
      .getState()
      .data.meals.find(
        (m: unknown) => (m as { id: string }).id === input.mealId,
      ) as { data: { items: { food: Record<string, unknown> }[] } };
    if (String(input.description).includes("מיונז"))
      return {
        mealId: input.mealId,
        expectedVersion: input.expectedVersion,
        items: applyFoodCorrection(
          {
            changes: [],
            additions: [
              {
                mentionedText: "מיונז",
                name: "מיונז",
                basis: "g",
                quantity: 15,
                quantityLow: 15,
                quantityHigh: 15,
                per100: { kcal: 680, protein: 1, carbs: 1, fat: 74 },
                assumption: "לפי התיקון שלך",
              },
            ],
          },
          row.data.items,
          String(input.description),
        ),
      };
    return {
      mealId: input.mealId,
      expectedVersion: input.expectedVersion,
      items: row.data.items.map((i) => ({
        ...i,
        food: { ...i.food, name: "דג", source: "ai" },
      })),
    };
  }
  if (input.action === "nutrition") {
    if (new URLSearchParams(location.search).has("photo-progress"))
      await new Promise((r) => setTimeout(r, 1800));
    if (new URLSearchParams(location.search).has("photo-empty") && !String(input.description ?? "").trim())
      return {
        analysisId: input.requestId,
        items: [],
        needsClarification: false,
        question: "",
      };
    if (
      new URLSearchParams(location.search).has("hint-retry") &&
      calls.filter((c) => c.action === "nutrition").length === 2
    ) throw new Error("temporary_failure");
    if (
      new URLSearchParams(location.search).has("photo-retry") &&
      calls.filter((c) => c.action === "nutrition").length === 1
    )
      throw new Error("temporary_failure");
    return {
      analysisId: input.requestId,
      needsClarification: false,
      question: "",
      items: [
        {
          name: "אורז לבן מבושל",
          quantity: 150,
          quantityLow: 100,
          quantityHigh: 200,
          basis: "g",
          source: "usda",
          assumption: "כמות ניתנת לתיקון",
          per100: { kcal: 130, protein: 2.7, carbs: 28.2, fat: 0.3 },
        },
      ],
    };
  }
  if (input.action === "history") return { versions: [] };
  return { applied: true };
}
Object.assign(window, {
  wellnessFixture: {
    calls,
    prepareImage,
    meals: () => useHealthStore.getState().data.meals,
    trainingExamples: () => trainingExamples,
    advanceMealVersion: (id: string) => useHealthStore.setState((s) => ({ data: { ...s.data, meals: s.data.meals.map((m) => {
      const row = m as { id: string; version: number };
      return row.id === id ? { ...row, version: row.version + 1 } : row;
    }) } })),
    foods: () => useHealthStore.getState().data.personal_foods,
    clear: () => {
      calls.length = 0;
    },
  },
});

export const useIdentity = create(() => ({ actingMemberId: "preview-member" }));
export const useAppStore = create(() => ({
  members: {
    "preview-member": {
      display_name: document.documentElement.lang === "he" ? "דנה" : "Dana",
    },
  },
}));
if (new URLSearchParams(location.search).has("preview")) {
  const today = localDate(profile.data.timezone);
  if (new URLSearchParams(location.search).has("progress-series")) {
    data.weight_logs = dateRange(today,2).map((date,index)=>({ id:crypto.randomUUID(),version:1,owner_user_id:useHealthStore.getState().owner,data:payloadSchemas.weight_logs.parse({date,weight:80-index*.5}) }));
  }
  if (new URLSearchParams(location.search).has("nutrition-only")) profile.data.workoutsEnabled=false;
  if (new URLSearchParams(location.search).has("daily-populated")) {
    const he = document.documentElement.lang === "he";
    data.meals = [{ id: crypto.randomUUID(), version: 1, owner_user_id: useHealthStore.getState().owner,
      data: payloadSchemas.meals.parse({ date: today, kind: "lunch", name: he ? "עוף, אורז וסלט" : "Chicken, rice & salad", items: [
        { id: crypto.randomUUID(), quantity: 120, food: { id: "test-chicken", name: he ? "חזה עוף צלוי" : "Grilled chicken", basis: "g", source: "manual", per100: { kcal: 165, protein: 31, carbs: 0, fat: 3.6 } } },
        { id: crypto.randomUUID(), quantity: 180, food: { id: "test-rice", name: he ? "אורז מבושל" : "Cooked rice", basis: "g", source: "manual", per100: { kcal: 130, protein: 2.7, carbs: 28, fat: .3 } } },
        { id: crypto.randomUUID(), quantity: 90, food: { id: "test-salad", name: he ? "סלט ירקות" : "Vegetable salad", basis: "g", source: "manual", per100: { kcal: 25, protein: 1, carbs: 4, fat: .2 } } },
      ] }) }];
    if (new URLSearchParams(location.search).has("daily-over")) {
      const meal = data.meals[0] as {data:{items:{quantity:number}[]}};
      meal.data.items.forEach((item)=>{ item.quantity *= 6; });
    }
  }
  data.nutrition_goals = [
    {
      id: crypto.randomUUID(),
      version: 1,
      data: {
        date: today,
        kcal: 2000,
        protein: 100,
        carbs: 250,
        fat: 65,
        method: "manual",
      },
    },
  ];
  data.workout_plans = [
    {
      id: crypto.randomUUID(),
      version: 1,
      data: makeProgram(
        {
          plans: [
            {
              name:
                document.documentElement.lang === "he"
                  ? "יום 1 — כל הגוף"
                  : "Day 1 — Full Body",
              exercises: [
                "Bodyweight_Squat",
                "Glute_Bridge",
                "Push_Up",
                "Dumbbell_Row",
                "Plank",
              ].map((catalogId) => ({
                catalogId,
                sets: 2,
                reps: 10,
                rest: 60,
              })),
            },
          ],
        },
        parsePreferences({
          goal: "muscle",
          experience: "beginner",
          days: [0, 2, 4],
          minutes: 45,
          split: "full_body",
          focus: [],
          equipment: ["bodyweight", "dumbbell"],
          avoid: [],
          notes: "",
        }),
        today,
      ).changes[0].data,
    },
  ];
}
