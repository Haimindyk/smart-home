/** Share as a whole percent, or null when there is nothing to divide. */
export function percent(part: number, whole: number): number | null {
  return whole > 0 ? Math.round((part / whole) * 100) : null;
}

export function seconds(ms: number | null): string | null {
  return ms == null ? null : (ms / 1000).toFixed(ms < 10_000 ? 1 : 0);
}
