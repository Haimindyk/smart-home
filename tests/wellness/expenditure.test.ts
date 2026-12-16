import { describe, expect, it } from "vitest";
import { checkIn, estimateExpenditure, loggingStreak, trendWeights } from "@/lib/health/expenditure";

const date = (i: number) => new Date(Date.UTC(2026, 10, 1 + i)).toISOString().slice(0, 10);
// 28 days eating 2200 and losing 0.5 kg a week (weigh-in every other day): real expenditure = 2200 + 0.5/7*7700 = 2750.
const losing = Array.from({ length: 28 }, (_, i) => ({ date: date(i), intake: 2200, weight: i % 2 === 0 ? 90 - (0.5 / 7) * i : null }));

describe("adaptive expenditure", () => {
  it("measures expenditure from intake and the weight trend", () => {
    const r = estimateExpenditure(losing, null, "maintain");
    expect(r.status).toBe("ready");
    if (r.status !== "ready") return;
    expect(r.observed).toBe(2750);
    expect(r.tdee).toBe(2750);
    expect(r.weeklyChange).toBeCloseTo(-0.5, 5);
    expect(r.suggestedKcal).toBe(2750);
    expect(r.confidence).toBe(1);
  });
  it("blends with the formula while data is thin, and applies the objective and activity credits", () => {
    const short = losing.slice(0, 14).map((d) => ({ ...d, credit: 100 }));
    const r = estimateExpenditure(short, 2400, "lose");
    if (r.status !== "ready") throw new Error("expected ready");
    // 14 days, 7 weigh-ins: confidence = 14/21 * 7/8 = 0.5833; tdee = 2400 + 0.5833*(2750-2400) = 2604
    expect(r.confidence).toBeCloseTo(0.5833, 3);
    expect(r.tdee).toBe(2604);
    // (2604.17 - 100) * 0.85 = 2128.5 -> 2130
    expect(r.suggestedKcal).toBe(2130);
  });
  it("waits for enough days and weigh-ins, and ignores partly logged days", () => {
    const r = estimateExpenditure(losing.slice(0, 8), null, "maintain");
    expect(r).toEqual({ status: "collecting", loggedDays: 8, weighIns: 4, neededDays: 10, neededWeighIns: 4 });
    const partial = losing.map((d, i) => (i % 3 === 0 ? { ...d, intake: 400 } : d));
    const p = estimateExpenditure(partial, null, "maintain");
    if (p.status !== "ready") throw new Error("expected ready");
    expect(p.averageIntake).toBe(2200);
    expect(p.loggedDays).toBe(18);
  });
});

describe("trend weight and streak", () => {
  it("smooths a single odd weigh-in", () => {
    const t = trendWeights([{ date: "2026-11-01", kg: 80 }, { date: "2026-11-02", kg: 82 }, { date: "2026-11-04", kg: 80 }]);
    expect(t[1].kg).toBeCloseTo(80.2, 5);
    // gap of 2 days: a = 1 - 0.9^2 = 0.19 -> 80.2 + 0.19 * (80 - 80.2) = 80.162
    expect(t[2].kg).toBeCloseTo(80.162, 5);
  });
  it("counts days in a row up to today or yesterday", () => {
    expect(loggingStreak(new Set(["2026-11-28", "2026-11-29", "2026-11-30"]), "2026-11-30")).toBe(3);
    expect(loggingStreak(new Set(["2026-11-28", "2026-11-29"]), "2026-11-30")).toBe(2);
    expect(loggingStreak(new Set(["2026-11-27", "2026-11-29"]), "2026-11-30")).toBe(1);
    expect(loggingStreak(new Set(["2026-11-30", "2026-12-01"]), "2026-12-01")).toBe(2);
    expect(loggingStreak(new Set(), "2026-12-01")).toBe(0);
  });
});

describe("weekly check-in", () => {
  it("moves part way, once a week", () => {
    expect(checkIn(2000, 2400, "2026-11-01", "2026-11-10")).toBe(2140);
    expect(checkIn(2000, 1950, null, "2026-11-10")).toBe(1950);
    expect(checkIn(1300, 1000, null, "2026-11-10")).toBe(1200);
    expect(checkIn(2000, 2030, null, "2026-11-10")).toBeNull();
    expect(checkIn(2000, 2400, "2026-11-05", "2026-11-10")).toBeNull();
  });
});
