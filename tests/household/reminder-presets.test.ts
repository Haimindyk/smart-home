import { describe, expect, it } from "vitest";
import { reminderPresets, toLocalInputValue } from "@/lib/reminders/presets";

describe("reminder presets", () => {
  it("offers in an hour, tonight and tomorrow morning during the day", () => {
    const now = new Date(2026, 11, 1, 10, 15, 42);
    const presets = reminderPresets(now);
    expect(presets.map((p) => p.key)).toEqual(["inOneHour", "tonight", "tomorrowMorning"]);
    expect(toLocalInputValue(presets[0].at)).toBe("2026-12-01T11:15");
    expect(toLocalInputValue(presets[1].at)).toBe("2026-12-01T20:00");
    expect(toLocalInputValue(presets[2].at)).toBe("2026-12-02T09:00");
  });

  it("drops tonight once the evening is (almost) here", () => {
    const presets = reminderPresets(new Date(2026, 11, 1, 19, 30));
    expect(presets.map((p) => p.key)).toEqual(["inOneHour", "tomorrowMorning"]);
  });

  it("rolls tomorrow over month ends", () => {
    const [, , tomorrow] = reminderPresets(new Date(2026, 11, 31, 8, 0));
    expect(toLocalInputValue(tomorrow.at)).toBe("2027-01-01T09:00");
  });
});

describe("repeating reminder start", async () => {
  const { firstOccurrence } = await import("@/lib/reminders/presets");
  it("starts today when the time is still ahead, otherwise tomorrow", () => {
    expect(toLocalInputValue(firstOccurrence(new Date(2026, 11, 2, 7, 0), "08:30"))).toBe("2026-12-02T08:30");
    expect(toLocalInputValue(firstOccurrence(new Date(2026, 11, 2, 9, 0), "08:30"))).toBe("2026-12-03T08:30");
  });
  it("finds the next chosen weekday (2 Dec 2026 is a Wednesday)", () => {
    expect(toLocalInputValue(firstOccurrence(new Date(2026, 11, 2, 9, 0), "20:00", 0))).toBe("2026-12-06T20:00");
    expect(toLocalInputValue(firstOccurrence(new Date(2026, 11, 2, 9, 0), "20:00", 3))).toBe("2026-12-02T20:00");
    expect(toLocalInputValue(firstOccurrence(new Date(2026, 11, 2, 21, 0), "20:00", 3))).toBe("2026-12-09T20:00");
  });
});
