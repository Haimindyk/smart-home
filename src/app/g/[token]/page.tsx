import type { Metadata } from "next";
import { createClient as createSupabase } from "@supabase/supabase-js";
import { supabaseUrl, supabaseAnonKey } from "@/lib/supabase/env";
import type { Database } from "@/types/database";

/** A list someone in the household shared with a guest: view only, no sign-in, gone once the link expires or is revoked. */
export const metadata: Metadata = {
  title: "K&H · רשימה משותפת",
  robots: { index: false, follow: false },
  referrer: "no-referrer",
};

type GuestItem = { title: string; emoji: string | null; quantity: number | null; unit: string | null; done: boolean; note: boolean };
type GuestList = { name: string; emoji: string | null; kind: string; expiresAt: string; items: GuestItem[] };

async function load(token: string): Promise<GuestList | null> {
  if (!/^[0-9a-f]{64}$/.test(token)) return null;
  const supabase = createSupabase<Database>(supabaseUrl, supabaseAnonKey, { auth: { persistSession: false, autoRefreshToken: false } });
  const { data, error } = await supabase.rpc("guest_list", { p_token: token });
  if (error || !data || typeof data !== "object") return null;
  return data as unknown as GuestList;
}

function amount(item: GuestItem) {
  if (item.quantity == null || (item.quantity === 1 && !item.unit)) return null;
  return `×${item.quantity}${item.unit ? ` ${item.unit}` : ""}`;
}

export default async function GuestPage({ params }: { params: Promise<{ token: string }> }) {
  const { token } = await params;
  const list = await load(token);
  if (!list) {
    return (
      <main dir="rtl" className="mx-auto w-full max-w-xl flex-1 px-4 py-16 text-center">
        <h1 className="text-2xl font-bold">הקישור לא פעיל</h1>
        <p className="mt-2 text-muted-foreground">פג התוקף שלו או שבוטל. אפשר לבקש קישור חדש ממי ששלח אותו.</p>
      </main>
    );
  }
  const open = list.items.filter((i) => !i.done);
  const done = list.items.filter((i) => i.done);
  const until = new Date(list.expiresAt).toLocaleDateString("he-IL", { day: "numeric", month: "long", timeZone: "Asia/Jerusalem" });
  return (
    <main dir="rtl" className="mx-auto w-full max-w-xl flex-1 px-4 py-8">
      <p className="text-sm text-muted-foreground">K&amp;H · צפייה בלבד</p>
      <h1 className="mt-1 text-3xl font-bold">
        {list.emoji ? `${list.emoji} ` : ""}
        {list.name}
      </h1>
      <p className="mt-1 text-sm text-muted-foreground">
        {open.length} פתוחים · הקישור פעיל עד {until}
      </p>
      <ul className="mt-6 grid gap-2" aria-label="פריטים פתוחים">
        {open.map((item, i) => (
          <li key={i} className="flex items-center gap-3 rounded-xl border bg-card px-4 py-3">
            <span aria-hidden className="size-4 shrink-0 rounded-full border-2 border-muted-foreground/50" />
            <span className="flex-1">
              {item.emoji ? `${item.emoji} ` : ""}
              {item.title}
            </span>
            {amount(item) && <span className="text-sm text-muted-foreground">{amount(item)}</span>}
          </li>
        ))}
        {open.length === 0 && <li className="text-muted-foreground">אין פריטים פתוחים 🎉</li>}
      </ul>
      {done.length > 0 && (
        <>
          <h2 className="mt-8 text-sm font-semibold text-muted-foreground">הושלמו לאחרונה</h2>
          <ul className="mt-2 grid gap-1" aria-label="הושלמו לאחרונה">
            {done.map((item, i) => (
              <li key={i} className="px-4 py-1 text-muted-foreground line-through">
                {item.title}
              </li>
            ))}
          </ul>
        </>
      )}
    </main>
  );
}
