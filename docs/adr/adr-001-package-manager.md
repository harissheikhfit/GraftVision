# ADR-001 — Package manager and workspace tooling

**Status:** Accepted
**Date:** 2026-10-14
**Task:** DOC-011

## Summary

GraftVision standardises on **pnpm 11.17.0** as the sole package manager and
**Turborepo** as the monorepo task orchestrator, with one canonical lockfile
(`pnpm-lock.yaml`) and workspace definitions in `pnpm-workspace.yaml`.

## Context

The repository is a monorepo (`apps/web`, `apps/scan`, `apps/present`;
`packages/auth`, `packages/config`, `packages/database`, `packages/types`,
`packages/ui`) whose build, test, lint, typecheck and database tooling must run
identically for every contributor. Task FOUNDATION-001 (Done, 2026-09-28)
required selecting npm or pnpm, documenting the choice, and generating one
canonical lockfile. The implementation already records the decision:

- Root `package.json`: `"packageManager": "pnpm@11.17.0"`, `engines`
  `{ "node": "^22.13.0 || >=24.0.0", "pnpm": "11.17.0" }`.
- `pnpm-lock.yaml` is the only lockfile present (no `package-lock.json`,
  `yarn.lock`).
- `pnpm-workspace.yaml` declares `apps/*` and `packages/*` and strict
  install/build policy (see Decision).
- `turbo.json` orchestrates `build`, `dev`, `lint`, `test` across workspaces and
  references `pnpm-workspace.yaml` in `globalDependencies`; root scripts delegate
  through `turbo run`.

## Options considered

| Option | Benefits | Risks |
|---|---|---|
| **npm workspaces** | Familiar, ships with Node, simplest toolchain | Single-version hoisting only; slower installs; weaker workspace isolation |
| **Yarn (classic/Berry)** | Good caching, PnP option | Extra migration surface; PnP incompatible with several tooling paths used here |
| **pnpm** | Content-addressable store, strict dependency isolation, fast installs, exact version pinning, `allowBuilds` gate for install scripts | Additional toolchain to install; `packageManager` field enforcement requires Corepack or explicit pnpm |

## Decision

Adopt **pnpm 11.17.0** as the only supported package manager and **Turborepo**
for task orchestration:

- `package.json` pins `"packageManager": "pnpm@11.17.0"` and the engines field;
  contributors use exactly this version.
- `pnpm-lock.yaml` is the canonical lockfile; no other lockfile is committed.
- `pnpm-workspace.yaml` defines workspaces (`apps/*`, `packages/*`) and supply-chain
  policy: `autoInstallPeers: false`, `happy-dom: "-"` override, and
  `allowBuilds: { onnxruntime-node: false, sharp: true, unrs-resolver: true }`
  — lifecycle scripts run only for explicitly approved packages.
- Root scripts (`build`, `dev`, `lint`, `format`, `migration:create`, `db:*`,
  `auth:*`, policy verifiers) all execute through pnpm + turbo.

## Consequences

- **Positive:** reproducible installs across machines; strict peer-dependency
  errors surface version drift early instead of masking it; turbo's dependency
  graph gives correct `build`/`test`/`lint` ordering across apps and packages.
- **Negative:** contributors must install pnpm 11.17.0 (not npm) or commands fail
  under the `packageManager` pin; turbo introduces a second configuration surface.
- **Migration path:** if the project ever moves off pnpm, the migration is a new
  ADR plus regenerating the lockfile from the same pinned dependency ranges.

## Security and privacy implications

- **Supply-chain:** `allowBuilds` restricts install-time lifecycle scripts to a
  declared allow-list (default-deny for new packages), reducing the blast radius
  of a compromised package running code at install time. The `happy-dom: "-"`
  override removes an unneeded dependency from the graph entirely.
- **`autoInstallPeers: false`:** prevents implicit dependency resolution that can
  hide typosquatting or version-drift vectors; every peer dependency must be
  declared explicitly and appears in the lockfile.
- **Lockfile integrity:** one canonical `pnpm-lock.yaml` is the audit surface for
  dependency review; any change to it should be reviewed for unexpected new
  dependencies or changed integrity hashes.
- **Reproducibility:** the pinned `packageManager` and engines fields stop builds
  from silently succeeding on a different toolchain version than the one tested.
- **Privacy:** no patient or clinic data is involved; the toolchain itself handles
  no clinical content.

## References

- `package.json` (root), `pnpm-workspace.yaml`, `pnpm-lock.yaml`, `turbo.json`
- `docs/SYSTEM_ARCHITECTURE.md` — monorepo layout
- TASKS.md — FOUNDATION-001 (Done 2026-09-28)
