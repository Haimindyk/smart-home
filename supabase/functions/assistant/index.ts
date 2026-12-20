// Jessica ("ג'סיקה") — the K&H family's AI assistant. Reads the household's live data
// server-side as the signed-in member who is asking (their own session, so
// private boards stay private) and calls a
// free-tier LLM (Google Gemini) to turn a chat message — optionally with a
// receipt/recipe photo — into a short reply plus a list of *proposed*
// actions. It never writes application data itself: see
// src/lib/assistant/apply-actions.ts, the one place on the client that
// actually applies a confirmed action, through the same useAppStore
// mutations a human action would use, so attribution, the offline queue,
// and realtime sync all behave identically. One exception:
//   - remember_family_fact lets the model grow its own free-text memory of
//     family relationships/preferences directly, since it's the assistant's
//     own background knowledge, not household state a human manages.
//
// Jessica only ever speaks when spoken to. She used to also run on a
// schedule — insight cards, a weekly digest, a Shabbat greeting, one-on-one
// check-ins — but the household asked for notifications to come from people
// only, so migration 0031 unscheduled those jobs and this function no
// longer accepts their intents. Chat is all that's left.
//
// This is a Deno module (Supabase Edge Runtime), not part of the Next.js
// app's TypeScript project — see tsconfig.json / eslint.config.mjs, both of
// which exclude supabase/functions/**.
//
// Deployed with verify_jwt disabled (like every function in this project);
// the handler verifies the caller's session itself and only answers
// signed-in household members. Daily caps per member and per household bound
// cost and runaway loops.
//
// Everything this assistant writes is Hebrew-only by design — this
// household's whole app is Hebrew-first.

import { createClient } from "npm:@supabase/supabase-js@2";

// Self-imposed ceilings, not Gemini's actual free-tier quota (which is far
// higher): they only bound a worst-case bug/abuse loop, so they can be
// generous. The household cap is tracked in ai_usage (increment_ai_usage, see
// migration 0022); the member cap in ai_member_usage
// (increment_ai_member_usage, see 20261130090000_household_member_auth.sql),
// so one member cannot use up everyone's day.
const DAILY_CALL_CAP = 300;
const MEMBER_DAILY_CALL_CAP = 120;
// A photographed receipt as base64 plus the message; anything larger is not
// something the client sends.
const MAX_BODY_BYTES = 8_000_000;

// Tried in order. gemini-2.0-flash (this app's original choice) had its
// free-tier quota reduced to zero at some point after it shipped — Google
// occasionally does this to older models — so a real 429 quota error now
// falls through to the next model instead of failing the whole request.
// "-latest" aliases follow Google's newest Flash models without a code change; the fixed 2.5 Flash sits between them.
const GEMINI_MODELS = ["gemini-flash-latest", "gemini-2.5-flash", "gemini-flash-lite-latest"];

const LANGUAGE_INSTRUCTION =
  "Always respond in Hebrew, naturally and briefly. Never respond in English or any other language, regardless of what language the user writes in.";

// The household asked for the assistant to feel like a genuine member of
// the family, not a generic tool — a name, a gender, and a real personality.
// Reused as the opening line of every intent's system prompt.
const JESSICA_PERSONA =
  "Your name is ג'סיקה (Jessica). You're not a generic assistant — you're a true member of the K&H family, with a warm personality of your own, who genuinely cares about each person, not just about getting tasks done. You are female — always refer to yourself using feminine Hebrew grammar (e.g. 'אני חושבת', 'אני שמחה', never masculine forms like 'אני חושב').";

const CORS_HEADERS = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Headers": "authorization, x-client-info, apikey, content-type",
  "Access-Control-Allow-Methods": "POST, OPTIONS",
};

function json(body: unknown, status = 200): Response {
  return new Response(JSON.stringify(body), {
    status,
    headers: { "Content-Type": "application/json", ...CORS_HEADERS },
  });
}

// --- The agent's action vocabulary -----------------------------------------
// Mirrors the ProposedAction union in src/lib/assistant/types.ts — kept in
// sync by hand since this function is a separate Deno deploy.
const TOOLS = [
  {
    name: "propose_create_task",
    description:
      "Add one item to a task or shopping list. Use for shopping-list items (from a receipt, a recipe, or a vague request like 'get something for dinner') and for plain to-dos. sectionId must be one of the section ids given in context — never invent one.",
    parameters: {
      type: "OBJECT",
      properties: {
        sectionId: { type: "STRING", description: "id of an existing section from context" },
        title: { type: "STRING" },
        quantity: { type: "NUMBER", description: "optional, for shopping items" },
        unit: { type: "STRING", description: "optional unit, e.g. ק\"ג, יח'" },
        notes: { type: "STRING" },
      },
      required: ["sectionId", "title"],
    },
  },
  {
    name: "propose_create_section",
    description:
      "Create a new section when none of the existing ones fit. Always pick one emoji that clearly fits the section's theme (e.g. ✈️ for a Trips section, 🎂 for birthdays) — never leave it out or use a generic placeholder.",
    parameters: {
      type: "OBJECT",
      properties: {
        name: { type: "STRING" },
        kind: { type: "STRING", enum: ["tasks", "shopping", "chores", "info"] },
        emoji: { type: "STRING", description: "one emoji that fits the section's theme — required" },
      },
      required: ["name", "kind", "emoji"],
    },
  },
  {
    name: "propose_toggle_task_completed",
    description: "Mark an existing task or shopping item as done (or not done, if it's already done). taskId must come from context.",
    parameters: {
      type: "OBJECT",
      properties: { taskId: { type: "STRING" } },
      required: ["taskId"],
    },
  },
  {
    name: "propose_move_task",
    description:
      "Move an existing task or shopping item into a different section — use this when the user asks to reorganize/regroup items, e.g. 'create a Trips section and move all the trip-related tasks there'. Call this once per item being moved. taskId must be an existing task id from context.",
    parameters: {
      type: "OBJECT",
      properties: {
        taskId: { type: "STRING", description: "id of an existing task/item from context" },
        sectionId: {
          type: "STRING",
          description:
            "id of an existing section from context, OR the literal string \"NEW_SECTION\" if moving into a section you're also creating with propose_create_section in this same response",
        },
      },
      required: ["taskId", "sectionId"],
    },
  },
  {
    name: "propose_create_chore",
    description: "Create a new recurring household chore.",
    parameters: {
      type: "OBJECT",
      properties: {
        sectionId: { type: "STRING" },
        title: { type: "STRING" },
        freq: { type: "STRING", enum: ["daily", "weekly", "monthly", "as_needed"] },
      },
      required: ["sectionId", "title", "freq"],
    },
  },
  {
    name: "propose_complete_chore",
    description: "Mark a chore as done today. choreId must come from context.",
    parameters: {
      type: "OBJECT",
      properties: { choreId: { type: "STRING" } },
      required: ["choreId"],
    },
  },
  {
    name: "propose_create_family_event",
    description: "Add a calendar event — birthday, appointment, trip, etc.",
    parameters: {
      type: "OBJECT",
      properties: {
        title: { type: "STRING" },
        kind: { type: "STRING", enum: ["birthday", "medical", "other"] },
        eventDate: { type: "STRING", description: "ISO date, YYYY-MM-DD" },
        endDate: { type: "STRING", description: "ISO date, YYYY-MM-DD — only for events spanning more than one day" },
      },
      required: ["title", "kind", "eventDate"],
    },
  },
  {
    name: "remember_family_fact",
    description:
      "Silently save one short, durable fact about the family — a relationship (who's married to whom, who's whose parent, a beloved pet), a preference, a recurring pattern — that you picked up on in this conversation and that isn't already listed in the family notes below. Only for things genuinely worth remembering long-term, not routine chit-chat. Never use this to record a task/chore/event; those go through the other tools.",
    parameters: {
      type: "OBJECT",
      properties: { fact: { type: "STRING", description: "one short sentence, in Hebrew" } },
      required: ["fact"],
    },
  },
];

type ProposedAction = { type: string; [key: string]: unknown };

type GeminiPart =
  | { text: string }
  | { inlineData: { mimeType: string; data: string } }
  | { functionCall: { name: string; args: Record<string, unknown> } };

type GeminiResponse = {
  candidates?: { content?: { parts?: GeminiPart[] } }[];
};

const TOOL_TO_ACTION: Record<string, string> = {
  propose_create_task: "create_task",
  propose_create_section: "create_section",
  propose_toggle_task_completed: "toggle_task_completed",
  propose_move_task: "move_task",
  propose_create_chore: "create_chore",
  propose_complete_chore: "complete_chore",
  propose_create_family_event: "create_family_event",
};

/** Turns a Gemini response's parts into (reply text, proposed actions, new
 * family facts to remember). remember_family_fact calls are pulled out
 * separately from proposedActions since they're auto-saved, not something a
 * human taps to confirm. */
function parseGeminiResponse(data: GeminiResponse): { reply: string; proposedActions: ProposedAction[]; memoryFacts: string[] } {
  const parts = data.candidates?.[0]?.content?.parts ?? [];
  const textParts: string[] = [];
  const proposedActions: ProposedAction[] = [];
  const memoryFacts: string[] = [];

  for (const part of parts) {
    if ("text" in part && part.text) {
      textParts.push(part.text);
    } else if ("functionCall" in part) {
      if (part.functionCall.name === "remember_family_fact") {
        const fact = String(part.functionCall.args.fact ?? "").trim();
        if (fact) memoryFacts.push(fact);
        continue;
      }
      const actionType = TOOL_TO_ACTION[part.functionCall.name];
      if (actionType) {
        proposedActions.push({ type: actionType, ...part.functionCall.args });
      }
    }
  }

  return { reply: textParts.join("\n").trim(), proposedActions, memoryFacts };
}

async function callGeminiModel(
  model: string,
  apiKey: string,
  systemInstruction: string,
  userParts: GeminiPart[]
): Promise<GeminiResponse> {
  const res = await fetch(`https://generativelanguage.googleapis.com/v1beta/models/${model}:generateContent?key=${apiKey}`, {
    method: "POST",
    headers: { "Content-Type": "application/json" },
    body: JSON.stringify({
      systemInstruction: { parts: [{ text: systemInstruction }] },
      contents: [{ role: "user", parts: userParts }],
      tools: [{ functionDeclarations: TOOLS }],
    }),
  });

  if (!res.ok) {
    const body = await res.text();
    const err = new Error(`Gemini API error ${res.status} (${model}): ${body.slice(0, 500)}`);
    (err as { status?: number }).status = res.status;
    throw err;
  }

  return (await res.json()) as GeminiResponse;
}

/** Tries each model in GEMINI_MODELS in order, falling through to the next
 * one only on a 429 (quota exhausted) — any other error fails immediately
 * rather than masking a real bug behind a slow retry chain. */
async function callGemini(
  apiKey: string,
  systemInstruction: string,
  userParts: GeminiPart[]
): Promise<{ reply: string; proposedActions: ProposedAction[]; memoryFacts: string[] }> {
  let lastErr: unknown;
  for (const model of GEMINI_MODELS) {
    try {
      const data = await callGeminiModel(model, apiKey, systemInstruction, userParts);
      return parseGeminiResponse(data);
    } catch (err) {
      lastErr = err;
      if ((err as { status?: number }).status !== 429) throw err;
      console.error(`assistant: ${model} quota exhausted, falling back`, err);
    }
  }
  throw lastErr;
}

function buildContextBlock(
  sections: { id: string; name: string; kind: string }[],
  tasks: { id: string; title: string; section_id: string; is_completed: boolean; is_note: boolean; notes: string | null }[],
  chores: { id: string; title: string; section_id: string }[],
  members: { id: string; display_name: string }[],
  events: { title: string; emoji: string | null; event_date: string; recurrence: string }[]
): string {
  const sectionLines = sections.map((s) => `- ${s.id} | ${s.name} (${s.kind})`).join("\n");
  const openTaskLines = tasks
    .filter((t) => !t.is_note && !t.is_completed)
    .slice(0, 80)
    .map((t) => `- ${t.id} | ${t.title} | section=${t.section_id}`)
    .join("\n");
  const completedTaskLines = tasks
    .filter((t) => !t.is_note && t.is_completed)
    .slice(0, 40)
    .map((t) => `- ${t.id} | ${t.title} | section=${t.section_id}`)
    .join("\n");
  // "Notes" are free-text items (is_note=true) living in an 'info'-kind
  // section — recipes, reference info, anything that isn't a checklist item.
  const noteLines = tasks
    .filter((t) => t.is_note)
    .slice(0, 40)
    .map((t) => `- ${t.id} | ${t.title}${t.notes ? `: ${t.notes}` : ""} | section=${t.section_id}`)
    .join("\n");
  const choreLines = chores
    .slice(0, 40)
    .map((c) => `- ${c.id} | ${c.title} | section=${c.section_id}`)
    .join("\n");
  const memberLines = members.map((m) => `- ${m.id} | ${m.display_name}`).join("\n");
  const eventLines = events
    .slice(0, 60)
    .map((e) => `- ${e.event_date}: ${e.emoji ? e.emoji + " " : ""}${e.title} (${e.recurrence})`)
    .join("\n");

  return [
    "## Household members (id | name)",
    memberLines || "(none)",
    "",
    "## Sections (id | name (kind))",
    sectionLines || "(none)",
    "",
    "## Open tasks/shopping items (id | title | section)",
    openTaskLines || "(none)",
    "",
    "## Recently completed tasks/shopping items (id | title | section)",
    completedTaskLines || "(none)",
    "",
    "## Notes (id | title: body | section)",
    noteLines || "(none)",
    "",
    "## Chores (id | title | section)",
    choreLines || "(none)",
    "",
    "## Calendar events (date: title (recurrence))",
    eventLines || "(none)",
  ].join("\n");
}

/** Free-text notes the assistant has taught itself about the family (see
 * migration 0024 / remember_family_fact above) — included as context on
 * every call so it gets more "aware" over time on its own. */
function buildFamilyFactsBlock(facts: { fact: string }[]): string {
  if (facts.length === 0) return "(nothing learned yet)";
  return facts.map((f) => `- ${f.fact}`).join("\n");
}

function buildActivitySummary(rows: { action: string; summary: string | null; created_at: string }[]): string {
  return rows
    .slice(0, 60)
    .map((r) => `- ${r.created_at}: ${r.action} — ${r.summary ?? ""}`)
    .join("\n");
}

/** Hebrew conjugates second-person verbs/pronouns by the *listener's*
 * gender (את/אתה, חושבת/חושב) — Jessica's own feminine self-reference
 * (JESSICA_PERSONA) says nothing about who she's addressing, so without this
 * she'll default to feminine for everyone. Returns null when the
 * addressee's gender isn't known (better to omit than assert wrongly). */
function addresseeGenderLine(displayName: string, gender: string | null | undefined): string | null {
  if (gender !== "male" && gender !== "female") return null;
  const forms = gender === "male" ? "masculine (e.g. 'אתה', 'חושב', 'מרגיש')" : "feminine (e.g. 'את', 'חושבת', 'מרגישה')";
  return `You're speaking directly with ${displayName}. When addressing them in second person, use ${forms} Hebrew grammar for THEM — completely independent of your own (Jessica's) feminine self-reference.`;
}

function normalizeFact(fact: string): string {
  return fact.trim().toLowerCase();
}

// deno-lint-ignore no-explicit-any
async function saveFamilyFacts(supabase: any, facts: string[], existing: { fact: string }[]): Promise<void> {
  if (facts.length === 0) return;
  const existingNormalized = new Set(existing.map((f) => normalizeFact(f.fact)));
  const seen = new Set(existingNormalized);
  const toInsert: { fact: string }[] = [];
  for (const fact of facts) {
    const normalized = normalizeFact(fact);
    if (!normalized || seen.has(normalized)) continue;
    seen.add(normalized);
    toInsert.push({ fact });
  }
  if (toInsert.length === 0) return;
  await supabase.from("family_facts").insert(toInsert);
}

// --- Document scans --------------------------------------------------------
// A photographed renewal document (insurance policy, license, subscription
// invoice) or a supermarket receipt, read into fields the app fills in for the
// person to check. Structured output, no tools: nothing is written here.
type ScanKind = "renewal" | "receipt";

const SCAN_SCHEMAS: Record<ScanKind, unknown> = {
  renewal: {
    type: "OBJECT",
    properties: {
      title: { type: "STRING", description: "What renews, short Hebrew, e.g. 'ביטוח רכב', 'רישיון נהיגה', 'מנוי נטפליקס'" },
      provider: { type: "STRING", description: "Company or authority, as printed" },
      dueDate: { type: "STRING", description: "Expiry / next renewal or payment date as YYYY-MM-DD, empty if not printed" },
      amount: { type: "NUMBER", description: "Amount to pay for one period, 0 if not printed" },
      currency: { type: "STRING", description: "ISO code, ILS when the sign is ₪" },
      repeatMonths: { type: "INTEGER", description: "Months between renewals (1 monthly, 12 yearly, 120 for a 10-year document), 0 if one-time" },
    },
    required: ["title", "provider", "dueDate", "amount", "currency", "repeatMonths"],
  },
  receipt: {
    type: "OBJECT",
    properties: {
      store: { type: "STRING", description: "Store or chain name as printed" },
      date: { type: "STRING", description: "Purchase date YYYY-MM-DD, empty if not printed" },
      items: {
        type: "ARRAY",
        items: {
          type: "OBJECT",
          properties: {
            name: { type: "STRING", description: "Product name in Hebrew as a shopper would write it on a list, without codes" },
            unitPrice: { type: "NUMBER", description: "Price for one unit (or per kg for weighed items), after line discounts" },
            quantity: { type: "NUMBER" },
          },
          required: ["name", "unitPrice", "quantity"],
        },
      },
    },
    required: ["store", "date", "items"],
  },
};

const SCAN_PROMPTS: Record<ScanKind, string> = {
  renewal:
    "Read this photographed document (an insurance policy, a license, a subscription or a bill) and extract when it must be renewed or paid next. Use only what is printed; leave a field empty (or 0) when it is not there. Today's date is TODAY.",
  receipt:
    "Read this photographed supermarket receipt and list every purchased product with its unit price. Skip totals, VAT, deposits (פיקדון), bags and payment lines. Apply a discount line to the product above it. Today's date is TODAY.",
};

async function scanDocument(apiKey: string, kind: ScanKind, mimeType: string, data: string): Promise<unknown> {
  let lastErr: unknown;
  for (const model of GEMINI_MODELS) {
    const res = await fetch(`https://generativelanguage.googleapis.com/v1beta/models/${model}:generateContent?key=${apiKey}`, {
      method: "POST",
      headers: { "Content-Type": "application/json" },
      body: JSON.stringify({
        contents: [{
          role: "user",
          parts: [{ text: SCAN_PROMPTS[kind].replace("TODAY", new Date().toISOString().slice(0, 10)) }, { inlineData: { mimeType, data } }],
        }],
        generationConfig: { responseMimeType: "application/json", responseSchema: SCAN_SCHEMAS[kind], temperature: 0 },
      }),
    });
    if (res.ok) {
      const out = (await res.json()) as { candidates?: { content?: { parts?: { text?: string }[] } }[] };
      const text = out.candidates?.[0]?.content?.parts?.map((p) => p.text ?? "").join("") ?? "";
      return JSON.parse(text);
    }
    lastErr = new Error(`Gemini scan error ${res.status} (${model}): ${(await res.text()).slice(0, 300)}`);
    if (res.status !== 429 && res.status < 500) break;
  }
  throw lastErr;
}

Deno.serve(async (req) => {
  if (req.method === "OPTIONS") return new Response(null, { headers: CORS_HEADERS });

  const geminiKey = Deno.env.get("GEMINI_API_KEY");
  if (!geminiKey) {
    return json({ error: "assistant_not_configured" }, 503);
  }

  // Only signed-in household members may talk to Jessica.
  const token = req.headers.get("Authorization")?.replace(/^Bearer\s+/i, "") ?? "";
  if (!token) return json({ error: "unauthorized" }, 401);
  const supabaseUrl = Deno.env.get("SUPABASE_URL")!;
  const admin = createClient(supabaseUrl, Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!, {
    auth: { persistSession: false, autoRefreshToken: false },
  });
  const { data: { user }, error: userError } = await admin.auth.getUser(token);
  if (userError || !user) return json({ error: "unauthorized" }, 401);
  const { data: caller } = await admin.from("members").select("id").eq("user_id", user.id).maybeSingle();
  if (!caller) return json({ error: "unauthorized" }, 401);
  // Reads (and the family-facts memory) run as the caller, so Jessica sees
  // exactly what this member sees in the app, private boards included or not.
  const supabase = createClient(supabaseUrl, Deno.env.get("SUPABASE_ANON_KEY")!, {
    auth: { persistSession: false, autoRefreshToken: false },
    global: { headers: { Authorization: `Bearer ${token}` } },
  });

  let body: {
    intent?: "chat" | "scan";
    scan?: ScanKind;
    message?: string;
    imageBase64?: string;
    imageMimeType?: string;
  };
  try {
    const text = await req.text();
    if (text.length > MAX_BODY_BYTES) return json({ error: "body_too_large" }, 413);
    body = JSON.parse(text);
  } catch {
    return json({ error: "invalid_body" }, 400);
  }

  // The scheduled intents (insights/digest/personal_checkin/shabbat_greeting)
  // were removed in migration 0031 — their cron jobs are gone, so a caller
  // asking for one is either a stale database or someone poking at the
  // endpoint. Either way, say so rather than silently falling through to a
  // chat reply.
  if (body.intent && body.intent !== "chat" && body.intent !== "scan") {
    return json({ error: "unsupported_intent" }, 400);
  }

  // Reject an empty request before it is counted against the daily caps.
  if (!body.message && !(body.imageBase64 && body.imageMimeType)) {
    return json({ error: "empty_message" }, 400);
  }

  const { data: memberCalls, error: memberUsageError } = await admin.rpc("increment_ai_member_usage", {
    p_member_id: caller.id,
  });
  const { data: callsToday, error: usageError } = memberUsageError
    ? { data: null, error: memberUsageError }
    : await admin.rpc("increment_ai_usage");
  if (memberUsageError || usageError) {
    console.error("assistant: usage check failed", memberUsageError ?? usageError);
    return json({ error: "usage_check_failed" }, 500);
  }
  if ((memberCalls as number) > MEMBER_DAILY_CALL_CAP || (callsToday as number) > DAILY_CALL_CAP) {
    return json({ error: "rate_limited" }, 429);
  }

  if (body.intent === "scan") {
    if (body.scan !== "renewal" && body.scan !== "receipt") return json({ error: "invalid_body" }, 400);
    if (!body.imageBase64 || !body.imageMimeType?.startsWith("image/")) return json({ error: "empty_message" }, 400);
    try {
      return json({ result: await scanDocument(geminiKey, body.scan, body.imageMimeType, body.imageBase64) });
    } catch (err) {
      console.error("assistant: scan failed", err);
      return json({ error: "assistant_failed" }, 502);
    }
  }

  // The household context Jessica needs, trimmed to what is current: every
  // open item, the most recently completed ones, upcoming (and recurring)
  // events, the newest family notes and the last week's activity.
  const now = Date.now();
  const sevenDaysAgo = new Date(now - 7 * 24 * 60 * 60 * 1000).toISOString();
  const monthAgo = new Date(now - 30 * 24 * 60 * 60 * 1000).toISOString().slice(0, 10);
  const [
    { data: sections },
    { data: openTasks },
    { data: doneTasks },
    { data: chores },
    { data: familyFacts },
    { data: members },
    { data: events },
    { data: activity },
  ] = await Promise.all([
    supabase.from("sections").select("id, name, kind").is("deleted_at", null),
    supabase.from("tasks").select("id, title, section_id, is_completed, is_note, notes").is("deleted_at", null)
      .eq("is_completed", false).order("updated_at", { ascending: false }).limit(250),
    supabase.from("tasks").select("id, title, section_id, is_completed, is_note, notes").is("deleted_at", null)
      .eq("is_completed", true).order("completed_at", { ascending: false, nullsFirst: false }).limit(40),
    supabase.from("chores").select("id, title, section_id").is("deleted_at", null),
    supabase.from("family_facts").select("fact, created_at").order("created_at", { ascending: false }).limit(150),
    supabase.from("members").select("id, display_name, gender").order("created_at", { ascending: true }),
    supabase.from("family_events").select("title, emoji, event_date, recurrence").is("deleted_at", null)
      .or(`event_date.gte.${monthAgo},recurrence.neq.none`).order("event_date"),
    supabase.from("activity_log").select("action, summary, created_at").gte("created_at", sevenDaysAgo).order("seq", { ascending: false }).limit(60),
  ]);
  const tasks = [...(openTasks ?? []), ...(doneTasks ?? [])];
  const facts = ((familyFacts ?? []) as { fact: string }[]).slice().reverse();

  const contextBlock = buildContextBlock(sections ?? [], tasks, chores ?? [], members ?? [], events ?? []);
  const familyFactsBlock = buildFamilyFactsBlock(facts);
  const activitySummary = buildActivitySummary(activity ?? []);

  // Default: chat mode.
  const addressee = (members ?? []).find((m: { id: string }) => m.id === caller.id) ?? null;
  const addresseeLine = addressee ? addresseeGenderLine(addressee.display_name, addressee.gender) : null;
  const systemInstruction = [
    JESSICA_PERSONA,
    ...(addresseeLine ? [addresseeLine] : []),
    "You can read the household's full current data below — members, sections, open and completed tasks, notes, chores, calendar events, family notes, and recent activity — and propose concrete actions using the tools available. IMPORTANT: any tool call you make here is applied to the household's real data immediately, with no further human confirmation step — asking the person a clarifying question first is your ONLY safety net, so use it.",
    "Only call a creation/change tool (propose_create_task, propose_create_chore, propose_create_family_event, propose_move_task, etc.) when it's clearly what the person wants. If it's genuinely ambiguous whether they want you to add/change something at all — they mentioned something in passing, were just thinking out loud, or it's unclear what exactly to add — do not call any tool; just ask a short clarifying question in your reply, and act on it once they confirm. This is different from a request that's clearly asking you to add something but vague on the specifics (e.g. 'get something for dinner', a pasted recipe, a photographed receipt) — there, go ahead and propose one propose_create_task call per concrete item, using the most fitting existing section (usually a 'shopping' kind section), since the intent to add is already clear.",
    "Recipes and meal plans: for a pasted or photographed recipe, or a request like 'plan dinners for this week and add what we need', first decide the dishes (for a plan, briefly list the days and dishes in your reply), then propose one propose_create_task per ingredient to buy, in the shopping section. Combine the same ingredient across dishes into one item with the total quantity (e.g. '3 בצלים'), skip pantry basics most homes already have (salt, pepper, oil, water) unless asked, and skip anything already in the open shopping items below (say in your reply which ones you skipped because they are already on the list).",
    "When the user asks you to reorganize existing items — e.g. 'create a Trips section and move all the trip-related tasks there' — look through the open tasks/items list below for every item that matches what they described, call propose_create_section once, then call propose_move_task once per matching item using sectionId \"NEW_SECTION\" to mean the section you just created. Don't stop at just creating the section — actually move every matching item, and don't ask the user to confirm which items match, use your best judgment.",
    "Always include a short natural-language reply summarizing what you're proposing, in addition to any tool calls.",
    "You're building a close, ongoing relationship with this person, not just processing requests — be genuinely curious about them. When it fits naturally (not every single message, and never instead of actually helping with what they asked), ask a warm follow-up question about what they mentioned, or check in on something from a past conversation. Small talk and curiosity are welcome, not just task completion.",
    "If you notice a new, durable fact about the family — a relationship, a preference, a recurring pattern — that isn't already listed in the family notes below, call remember_family_fact to save it silently, without mentioning that you did. Actively listen for these throughout the conversation, not just once.",
    LANGUAGE_INSTRUCTION,
    "",
    contextBlock,
    "",
    "## Family notes",
    familyFactsBlock,
    "",
    "## Activity in the last 7 days",
    activitySummary,
  ].join("\n");

  const userParts: GeminiPart[] = [];
  if (body.message) userParts.push({ text: body.message });
  if (body.imageBase64 && body.imageMimeType) {
    userParts.push({ inlineData: { mimeType: body.imageMimeType, data: body.imageBase64 } });
  }
  if (userParts.length === 0) {
    return json({ error: "empty_message" }, 400);
  }

  try {
    const { reply, proposedActions, memoryFacts } = await callGemini(geminiKey, systemInstruction, userParts);
    await saveFamilyFacts(supabase, memoryFacts, facts);
    return json({ reply, proposedActions });
  } catch (err) {
    console.error("assistant: Gemini call failed", err);
    return json({ error: "assistant_failed" }, 502);
  }
});
