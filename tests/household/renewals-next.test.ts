import { describe, expect, it } from "vitest";
import { daysUntil, nextRenewal, yearlyCost } from "@/lib/renewals/next";

const key = (d: Date) => `${d.getFullYear()}-${d.getMonth() + 1}-${d.getDate()}`;

describe("nextRenewal", () => {
  it("keeps month-end dates at month end", () => {
    const now = new Date(2027, 0, 1);
    const feb = nextRenewal(new Date(2027, 0, 31), 1, now);
    expect(key(feb)).toBe("2027-2-28");
    expect(key(nextRenewal(feb, 1, now))).toBe("2027-3-31");
  });
  it("keeps the day of the month and the time", () => {
    const now = new Date(2027, 0, 1);
    expect(key(nextRenewal(new Date(2027, 0, 15, 9), 12, now))).toBe("2028-1-15");
    expect(nextRenewal(new Date(2027, 0, 15, 9), 1, now).getHours()).toBe(9);
    expect(key(nextRenewal(new Date(2027, 0, 30), 1, now))).toBe("2027-2-28");
  });
  it("moves a late renewal ahead of today", () => {
    const now = new Date(2027, 5, 10);
    expect(key(nextRenewal(new Date(2027, 0, 5), 1, now))).toBe("2027-7-5");
    expect(key(nextRenewal(new Date(2026, 2, 1), 12, now))).toBe("2028-3-1");
  });
  it("counts days and yearly cost", () => {
    expect(daysUntil(new Date(2027, 0, 11), new Date(2027, 0, 1, 23))).toBe(10);
    expect(yearlyCost(100, 1)).toBe(1200);
    expect(yearlyCost(600, 24)).toBe(300);
    expect(yearlyCost(50, null)).toBe(0);
  });
});
