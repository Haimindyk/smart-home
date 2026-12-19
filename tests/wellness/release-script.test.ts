import { describe, expect, it } from "vitest";
import { readdirSync, readFileSync } from "node:fs";

// Production applies migrations only through scripts/release-wellness.sql (see wellness-release.yml).
// A migration missing from it never reaches the live database, while the app code that needs it does.
const root = new URL("../../", import.meta.url);
const script = readFileSync(new URL("scripts/release-wellness.sql", root), "utf8");
// The 00xx files predate the release script and were applied by hand; everything dated is released by it.
const dated = readdirSync(new URL("supabase/migrations/", root)).filter((f) => /^\d{14}_.+\.sql$/.test(f));

describe("release script", () => {
  it.each(dated)("applies %s and records it", (file) => {
    const version = file.slice(0, 14);
    const name = file.slice(15, -4);
    expect(script).toContain(`\\ir ../supabase/migrations/${file}`);
    expect(script).toContain(`values('${version}','${name}'`);
    expect(script).toContain(`version='${version}'`);
  });

  it("applies migrations in order", () => {
    const order = [...script.matchAll(/\\ir \.\.\/supabase\/migrations\/(\d{14})_/g)].map((m) => m[1]);
    expect(order).toEqual([...order].sort());
  });
});
