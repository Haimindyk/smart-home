import { describe, expect, it } from "vitest";
import { activityCredit, restingKcal } from "../../src/lib/health/calculations";

const profile = { birthDate: "1990-01-01", height: 180, weight: 80, physiology: "male", activity: "light", objective: "lose" } as const;

describe("activity credit on the daily calorie target", () => {
  it("adds 75% of the activity beyond what the activity level already counts", () => {
    // Resting 1750; "light" already counts 1750 x 0.275 = 481.25 kcal of activity.
    expect(restingKcal(profile, "2026-12-16")).toBe(1750);
    expect(activityCredit(400, profile, "2026-12-16")).toBe(0);
    expect(activityCredit(881.25, profile, "2026-12-16")).toBe(300);
    expect(activityCredit(5000, profile, "2026-12-16")).toBe(1000);
    expect(activityCredit(null, profile, "2026-12-16")).toBe(0);
  });
  it("counts more usual activity for a more active level", () => {
    expect(activityCredit(881.25, { ...profile, activity: "moderate" }, "2026-12-16")).toBeLessThan(300);
    expect(activityCredit(881.25, { ...profile, activity: "sedentary" }, "2026-12-16")).toBeGreaterThan(300);
  });
  it("assumes a light day of 350 kcal without a complete profile", () => {
    expect(activityCredit(750, null, "2026-12-16")).toBe(300);
    expect(activityCredit(750, { activity: "light" }, "2026-12-16")).toBe(300);
  });
});
