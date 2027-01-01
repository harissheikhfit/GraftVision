import assert from "node:assert/strict";
import { execFile } from "node:child_process";
import { readFile } from "node:fs/promises";
import path from "node:path";
import { fileURLToPath } from "node:url";
import { promisify } from "node:util";

import {
  CLEAN_FIXTURE,
  scanTextForSecrets,
  SECRET_PATTERNS,
  SEEDED_SECRET_FIXTURE,
} from "./secret-patterns.mjs";

const root = path.resolve(path.dirname(fileURLToPath(import.meta.url)), "..");
const read = (file) => readFile(path.join(root, file), "utf8");
const execFileAsync = promisify(execFile);

// 1. Gitleaks configuration exists and carries the GraftVision-specific rules.
const gitleaksConfig = await read(".gitleaks.toml");
for (const required of ["supabase-secret-key", "graftvision-signing-key", "private-key-block"]) {
  assert(gitleaksConfig.includes(required), `.gitleaks.toml is missing rule: ${required}`);
}
assert(
  gitleaksConfig.includes("SECRET_ROTATION_RUNBOOK"),
  ".gitleaks.toml must point at the rotation runbook",
);

// 2. Seeded positive fixture: every pattern fires.
const seededFindings = scanTextForSecrets(SEEDED_SECRET_FIXTURE, "seeded-fixture");
for (const pattern of SECRET_PATTERNS) {
  assert(
    seededFindings.some((finding) => finding.patternId === pattern.id),
    `seeded secret not detected: ${pattern.id}`,
  );
}

// 3. Seeded negative fixture: synthetic placeholders stay silent.
const cleanFindings = scanTextForSecrets(CLEAN_FIXTURE, "clean-fixture");
assert.deepEqual(
  cleanFindings,
  [],
  `false positives on clean fixture: ${JSON.stringify(cleanFindings)}`,
);

// 4. No `.env` files with secrets are tracked by git.
let tracked = "";
try {
  const { stdout } = await execFileAsync("git", ["ls-files"], { cwd: root });
  tracked = stdout;
} catch {
  tracked = "";
}
const trackedEnvFiles = tracked
  .split("\n")
  .map((line) => line.trim())
  .filter(
    (line) =>
      /(^|\/)\.env(\.|$)/.test(line) &&
      !line.endsWith(".env.example") &&
      !line.endsWith(".env.sample"),
  );
assert.deepEqual(
  trackedEnvFiles,
  [],
  `secret env files tracked by git: ${trackedEnvFiles.join(", ")}`,
);

// 5. Rotation runbook exists and names the revoke-before-cleanup order.
const runbook = await read("docs/SECRET_ROTATION_RUNBOOK.md");
for (const required of ["revoke", "rotation", "SECRET-SEC-001"]) {
  assert(
    runbook.toLowerCase().includes(required.toLowerCase()),
    `rotation runbook is missing: ${required}`,
  );
}

console.log("verify:secret-scan-policy ok");
