import type { Metadata } from "next";
import { TestBuilds } from "@/components/pwa/test-builds";

export const metadata: Metadata = {
  title: "K&H · התקנת גרסת בדיקה",
  robots: { index: false, follow: false },
};

/** The admin's install page for test builds of the iPhone app (one per pull request), behind the family sign-in. */
export default function InstallPage() {
  return (
    <main className="mx-auto w-full max-w-2xl flex-1 px-4 py-8">
      <h1 className="text-2xl font-bold">גרסאות בדיקה לאייפון</h1>
      <p className="mt-2 text-sm text-muted-foreground">
        כל גרסה שנבנית לבדיקה, לפני מיזוג, מופיעה כאן. פותחים את הדף ב־Safari באייפון ולוחצים &quot;התקנה&quot;.
      </p>
      <TestBuilds />
    </main>
  );
}
