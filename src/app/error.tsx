"use client";

import { useEffect } from "react";
import { reportClientError } from "@/lib/errors/report";

/** Shown instead of a blank screen when a page crashes; the crash is reported. */
export default function Error({ error, unstable_retry }: { error: Error & { digest?: string }; unstable_retry: () => void }) {
  useEffect(() => {
    void reportClientError(error);
  }, [error]);

  return (
    <main className="mx-auto flex min-h-[60vh] max-w-sm flex-col items-center justify-center gap-4 p-6 text-center">
      <p className="text-4xl" aria-hidden="true">
        😕
      </p>
      <h1 className="text-lg font-semibold">משהו השתבש · Something went wrong</h1>
      <p className="text-sm text-muted-foreground">
        השינויים ששמרתם לא אבדו. אפשר לנסות שוב או לטעון את האפליקציה מחדש.
        <br />
        Your saved changes are safe. Try again, or reload the app.
      </p>
      <div className="flex gap-2">
        <button className="rounded-full bg-primary px-4 py-2 text-sm font-medium text-primary-foreground" onClick={() => unstable_retry()}>
          לנסות שוב · Try again
        </button>
        <button className="rounded-full border px-4 py-2 text-sm font-medium" onClick={() => location.reload()}>
          טעינה מחדש · Reload
        </button>
      </div>
    </main>
  );
}
