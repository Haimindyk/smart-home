import { isGroceryRunSection } from "@/lib/price-comparison/chains";

export const SECTION_TOOLS = ["scan", "share", "prices"] as const;
export type SectionTool = (typeof SECTION_TOOLS)[number];

/** Tools a new category of this kind starts with (what shopping categories always had). */
export function defaultTools(kind: string, name = ""): SectionTool[] {
  if (kind !== "shopping") return [];
  return isGroceryRunSection(name) || !name ? ["scan", "prices", "share"] : ["scan", "prices"];
}

/** The tools a category shows: its own choice when set, else the default for its kind. Only task and shopping lists have tools. */
export function sectionTools(section: { kind: string; name: string; tools?: string[] | null }): Set<SectionTool> {
  if (section.kind !== "tasks" && section.kind !== "shopping") return new Set();
  const chosen = section.tools ?? defaultTools(section.kind, section.name);
  return new Set(chosen.filter((t): t is SectionTool => (SECTION_TOOLS as readonly string[]).includes(t)));
}
