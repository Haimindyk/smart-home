"use client";

import { useEffect } from "react";
import { reportClientError } from "@/lib/errors/report";

/** Reports uncaught errors and unhandled promise rejections from anywhere in the page. */
export function ErrorReporter() {
  useEffect(() => {
    const onError = (event: ErrorEvent) => void reportClientError(event.error ?? event.message);
    const onRejection = (event: PromiseRejectionEvent) => void reportClientError(event.reason);
    window.addEventListener("error", onError);
    window.addEventListener("unhandledrejection", onRejection);
    return () => {
      window.removeEventListener("error", onError);
      window.removeEventListener("unhandledrejection", onRejection);
    };
  }, []);
  return null;
}
