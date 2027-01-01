import assert from "node:assert/strict";
import { readFile } from "node:fs/promises";
import path from "node:path";
import { fileURLToPath } from "node:url";

const root = path.resolve(path.dirname(fileURLToPath(import.meta.url)), "..");
const read = (file) => readFile(path.join(root, file), "utf8");

const [workspace, manifest, gates] = await Promise.all([
  read("pnpm-workspace.yaml"),
  read("package.json").then(JSON.parse),
  read("docs/DEPENDENCY_GATES.md"),
]);

// Lockfile committed.
await read("pnpm-lock.yaml").catch(() => {
  assert.fail("pnpm-lock.yaml must be committed");
});

// Install-time script control: allowBuilds must exist and deny by default.
assert(workspace.includes("allowBuilds"), "pnpm-workspace.yaml must configure allowBuilds");
assert(
  /onnxruntime-node:\s*false/.test(workspace),
  "allowBuilds must explicitly deny high-risk build scripts",
);

// Audit gate registered.
assert(
  typeof manifest.scripts["security:dependency-audit"] === "string" &&
    manifest.scripts["security:dependency-audit"].includes("pnpm audit"),
  "package.json must register security:dependency-audit",
);
assert(
  manifest.scripts["security:dependency-audit"].includes("--audit-level=high"),
  "audit gate must fail on high severity and above",
);

// Policy doc present with the no-unapproved-vendor rule.
const gatesLower = gates.toLowerCase();
for (const required of ["allowbuilds", "no unapproved vendor", "audit"]) {
  assert(gatesLower.includes(required), `dependency gates doc is missing: ${required}`);
}

assert(
  manifest.scripts["verify:dependency-policy"] === "node tooling/verify-dependency-policy.mjs",
  "package.json must register verify:dependency-policy",
);

console.log("verify:dependency-policy ok");
