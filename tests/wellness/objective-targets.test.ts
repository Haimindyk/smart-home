import { describe, expect, it } from "vitest";
import { calculateGoal } from "@/lib/health/calculations";

const base = { birthDate: "1990-06-15", height: 180, weight: 80, physiology: "male", activity: "light" } as const;
// Same numbers as GoalCalculatorTests on iOS.
describe("the objective shapes every target, not only calories", () => {
  it("maintain", () => {
    expect(calculateGoal({ ...base, objective: "maintain" } as never, "2026-06-15")).toMatchObject({ kcal: 2406, protein: 128, carbs: 294, fat: 80 });
  });
  it("recomposition: small deficit, the most protein", () => {
    expect(calculateGoal({ ...base, objective: "recomp" } as never, "2026-06-15")).toMatchObject({ kcal: 2286, protein: 176, carbs: 252, fat: 64 });
  });
  it("lose: moderate deficit with high protein; protein follows lean mass above BMI 30", () => {
    const loss = calculateGoal({ birthDate: "1990-06-15", height: 165, weight: 60, physiology: "female", activity: "sedentary", objective: "lose" } as never, "2026-06-15");
    expect(loss).toMatchObject({ kcal: 1316, protein: 120 });
    expect(calculateGoal({ ...base, weight: 130, objective: "lose" } as never, "2026-06-15").protein).toBe(175);
  });
  it("gain: a surplus with more carbs for training", () => {
    const gain = calculateGoal({ ...base, objective: "gain" } as never, "2026-06-15");
    expect(gain).toMatchObject({ kcal: 2647, protein: 144 });
    expect(gain.carbs).toBeGreaterThan(294);
  });
});
