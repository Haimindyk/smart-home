"use client";

import { useEffect } from "react";
import { reportClientError } from "@/lib/errors/report";

/** Last-resort screen when the root layout itself fails. It replaces the layout, so it brings its own html/body. */
export default function GlobalError({ error, unstable_retry }: { error: Error & { digest?: string }; unstable_retry: () => void }) {
  useEffect(() => {
    void reportClientError(error);
  }, [error]);

  return (
    <html lang="he" dir="rtl">
      <body style={{ fontFamily: "system-ui, sans-serif", margin: 0, display: "grid", placeItems: "center", minHeight: "100vh", textAlign: "center", padding: 24 }}>
        <title>K&H</title>
        <div style={{ maxWidth: 360 }}>
          <h1 style={{ fontSize: 18 }}>משהו השתבש · Something went wrong</h1>
          <p style={{ fontSize: 14, color: "#555" }}>השינויים ששמרתם לא אבדו. · Your saved changes are safe.</p>
          <button style={{ padding: "8px 16px", borderRadius: 999, border: "1px solid #ccc", marginInlineEnd: 8 }} onClick={() => unstable_retry()}>
            לנסות שוב · Try again
          </button>
          <button style={{ padding: "8px 16px", borderRadius: 999, border: "1px solid #ccc" }} onClick={() => location.reload()}>
            טעינה מחדש · Reload
          </button>
        </div>
      </body>
    </html>
  );
}
