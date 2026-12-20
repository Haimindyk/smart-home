import { createClient } from "@/lib/supabase/client";

export type RenewalScan = {
  title: string;
  provider: string;
  dueDate: string;
  amount: number;
  currency: string;
  repeatMonths: number;
};
export type ReceiptScan = { store: string; date: string; items: { name: string; unitPrice: number; quantity: number }[] };

/** A photo made smaller (longest side 1600px, JPEG) so it uploads fast and stays far under the function's limit. */
async function shrink(file: File): Promise<{ data: string; mimeType: string }> {
  const bitmap = await createImageBitmap(file);
  const scale = Math.min(1, 1600 / Math.max(bitmap.width, bitmap.height));
  const canvas = document.createElement("canvas");
  canvas.width = Math.round(bitmap.width * scale);
  canvas.height = Math.round(bitmap.height * scale);
  canvas.getContext("2d")?.drawImage(bitmap, 0, 0, canvas.width, canvas.height);
  const url = canvas.toDataURL("image/jpeg", 0.8);
  return { data: url.split(",")[1] ?? "", mimeType: "image/jpeg" };
}

/** Reads a photographed renewal document or receipt (the assistant function, free Gemini tier). */
export async function scanPhoto<K extends "renewal" | "receipt">(
  kind: K,
  file: File,
): Promise<(K extends "renewal" ? RenewalScan : ReceiptScan) | { error: string }> {
  const image = await shrink(file);
  const { data, error } = await createClient().functions.invoke("assistant", {
    body: { intent: "scan", scan: kind, imageBase64: image.data, imageMimeType: image.mimeType },
  });
  if (error) {
    const response = (error as { context?: unknown }).context;
    if (response instanceof Response) {
      const payload = (await response.json().catch(() => null)) as { error?: unknown } | null;
      if (typeof payload?.error === "string") return { error: payload.error };
    }
    return { error: "assistant_unreachable" };
  }
  if (!data?.result) return { error: (data?.error as string) ?? "assistant_failed" };
  return data.result;
}
