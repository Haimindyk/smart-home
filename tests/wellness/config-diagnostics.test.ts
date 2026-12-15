import { execFileSync } from "node:child_process";
import { expect, it } from "vitest";

it("reports configuration states without emitting secrets or opaque digests", () => {
  const report = JSON.parse(execFileSync("python3", ["-c", `
import runpy,json,hashlib
module=runpy.run_path('scripts/check-wellness-config.py')
print(json.dumps(module['summarize']([
 {'name':'WELLNESS_AI_ENABLED','value':hashlib.sha256(b'true').hexdigest()},
 {'name':'GEMINI_API_KEY','value':'synthetic-secret-never-print'},
 {'name':'OTHER_SETTING','value':'opaque-value-never-print'}
])))
`], { encoding: "utf8" }));
  expect(report).toMatchObject({ WELLNESS_AI_ENABLED: "true", GEMINI_API_KEY: "present" });
  expect(JSON.stringify(report)).not.toMatch(/synthetic-secret|opaque-value|b5bea41/);
});
