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
