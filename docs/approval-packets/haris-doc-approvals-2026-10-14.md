# Sign-off briefs for Haris Liaqat — Phase 0 document approvals (DOC-001–008)

**Requested by:** parent orchestrator, 2026-10-14
**Reviewer:** Haris Liaqat (product owner)
**Status of DOC-001–008:** Not Ready — implementation proceeded past these gates during the 2026-09-28 status reconciliation; these briefs are sign-off *material only*. Nothing is approved by this document; approval happens only through Haris's explicit recorded decision.
**Note:** `docs/TASKS.md` is untouched by this packet; no statuses change.

For each item below: what the document establishes, the exact decision being asked, the key risks and open items to weigh, and a signature block.

---

## DOC-001 — Approve PRD and Vision

Source documents: `docs/PRD.md` (867 lines), `docs/VISION.md` (382 lines)

### What the document establishes

The PRD defines GraftVision as a multi-tenant SaaS platform for hair-restoration clinics: one shared platform, each clinic with a private workspace; clinics are provisioned by Haris, access is payment-gated (monthly/quarterly/annual), and patient data is never deleted for non-payment (retained, inaccessible until resumed). Launch market is Pakistan with FACE Aesthetic Clinic Lahore as the initial validation clinic. The commercial direction is a manually sold SaaS — the VISION records a founding offer of PKR 30,000 onboarding + PKR 30,000 monthly, explicitly a pilot-stage founding offer, not permanent global pricing.

The product is deliberately **manual-first**: doctors complete planning and approve the final surgical plan through reliable manual workflows; AI-assisted capabilities and automatic 3D reconstruction are enhancements, never substitutes. AI output is always a provisional proposal, never autonomous clinical judgment, and every plan requires doctor approval. Explicit non-goals include no autonomous diagnosis, no guaranteed predictions, and no public patient portal in MVP.

### The exact decision Haris is being asked to make

- Approve the product scope, the Pakistan launch, the founding commercial model, and the expected outcomes.
- Confirm the 13-role model, multi-role rules, and clinical responsibilities at product level.
- Confirm the MVP / post-MVP boundary and the MoSCoW priorities.
- Authorise the team to begin `docs/SYSTEM_ARCHITECTURE.md` on the basis of the approved PRD.

### Key risks / open items to weigh

- **Retroactive approval:** implementation has already proceeded well beyond these gates (per the 2026-09-28 status reconciliation: 121 Done at the time of writing). Approving now validates work already built; check for any direction you would still want changed before more is built.
- Unresolved items requiring product-owner decisions (PRD §"Unresolved product decisions"): Pakistan launch compliance posture; required patient/history/consent fields; MFA and session policy; standard photo protocols and the supported device matrix; measurement calibration, graft formula, units, precision and rounding; required 3D formats and whether 3D upload is release-blocking; report templates, disclaimers, watermark and verification; patient/clinic retention, export, deletion and closure policy; pilot entitlements, limits, volumes, service targets and Should-Have scope; additional pilot clinics beyond FACE, baseline metrics, success thresholds, and release approvers.
- Approval is co-signed: clinical approver and security/privacy approver each have their own checklist lines.

**Signature:** ☐ Approved · ☐ Approved with notes · ☐ Rejected

Notes: ___________________________________________________________________________

Name: Haris Liaqat ___________________________ Date: ___________________________

---

## DOC-002 — Approve thirteen-role model

Source document: `docs/ROLE_PERMISSIONS.md` (528 lines)

### What the document establishes

Thirteen defined roles with least-privilege defaults. The hard boundaries: **doctor-only clinical authority** (only a doctor approves plans, measurements, hairlines, reports), tenant scope checked before role checks, platform roles have no default clinical access, sensitive actions are audited, and patient-safe outputs use explicit allowlists so internal data cannot leak into what a patient sees. Combined-role rules preserve immutable doctor-only and dual-approval restrictions; high-risk workflows name their approvers.

### The exact decision Haris is being asked to make

- Approve the thirteen-role model itself, combined-role rules, separation of duties, and role verification/visibility rules.
- Approve the permission action matrix and the high-risk workflow approvals.
- Confirm the remaining decisions (below) do not change the role model, only its boundary details.

### Key risks / open items to weigh

- 18 open permission decisions need owners (who verifies doctor assignments; whether Clinic Owner sees medical history; which planning fields assistants may draft; technician vs assistant procedure fields; whether Reception may start a consultation shell; report-coordinator fields; reviewer access to doctor notes; who approves support access and for how long; whether patient export needs doctor approval; who approves permanent deletion; which retention settings Pakistan clinics may change; access-review intervals; real-time notification events; which roles require MFA; temporary staff coverage limits; when second-doctor report review is needed; minimum support metadata).
- Security-critical: this document is the backbone of access control. Approving it while the 18 boundary details are open is only safe if you accept the stated interim defaults (minimum privilege: no optional clinical visibility, no assistant final authority, no unapproved clinical support access, no permanent deletion).
- Dr Sheraz must separately approve doctor-only authority; FACE must validate clinic defaults.

**Signature:** ☐ Approved · ☐ Approved with notes · ☐ Rejected

Notes: ___________________________________________________________________________

Name: Haris Liaqat ___________________________ Date: ___________________________

---

## DOC-003 — Approve product principles and flows

Source documents: `docs/PRODUCT_PRINCIPLES.md` (381 lines), `docs/USER_FLOWS.md` (779 lines)

### What the document establishes

Forty principles covering safe behaviour under uncertainty (unresolved decisions use the safer default), commercial and SaaS behaviour, and clinical safety: AI outputs are provisional proposals a doctor may import or edit — there is no AI "approved" status, no autonomous diagnosis, and every critical workflow has a manual fallback. PRODUCT_PRINCIPLES then becomes concrete in USER_FLOWS: the master patient journey (registration → consultation with hair present → surgery-day shaved assessment → procedure → follow-ups → long-term comparison), 140 atomic flows, 15 state diagrams, and a high-risk handoff checklist (e.g. reception cannot pass notes it cannot view; a technician cannot alter an approved plan; presentation receives exactly one approved session and clears on end/expiry).

### The exact decision Haris is being asked to make

- Approve the core, SaaS, commercial and decision principles (including the refusal to support autonomous-diagnosis or guaranteed-prediction requests).
- Approve the master journey, the MVP boundaries, and the open commercial flows.
- Confirm manual fallbacks are acceptable for every critical workflow.

### Key risks / open items to weigh

- 12 unresolved product decisions (AI quality/confidence thresholds for recapture or suppression; accepted physical-scaling methods; offline local-draft duration and cleanup on capture devices; conflict reconciliation; which report corrections trigger recipient notification or link revocation; access available while a subscription is inactive; deletion-recovery window; maximum support/presentation durations; what makes a follow-up comparison unsuitable; which reconciliation exceptions a doctor may approve; which clinic customisations are config vs platform feature; patient-facing labels for illustrative simulations).
- 18 unresolved workflow decisions (§47: photo views and exceptions per capture type; accepted 3D formats and the experimental reconstruction path; what counts as "material" change requiring reapproval; which report channels are permitted in Pakistan; retention/archive-recovery/deletion periods; MFA roles and session durations; closure export approval).
- Clinical approval of measurement, AI behaviour, reconciliation and comparison principles sits with Dr Sheraz — Haris's sign-off covers the commercial and workflow side.

**Signature:** ☐ Approved · ☐ Approved with notes · ☐ Rejected

Notes: ___________________________________________________________________________

Name: Haris Liaqat ___________________________ Date: ___________________________

---

## DOC-004 — Approve architecture and schema

Source documents: `docs/SYSTEM_ARCHITECTURE.md` (1307 lines), `docs/DATABASE_SCHEMA.md` (1415 lines)

### What the document establishes

The architecture: one shared, managed multi-tenant platform in a Turborepo monorepo (Next.js 16 App Router + React 19 + strict TypeScript; three apps — `apps/web`, `apps/scan`, `apps/present` — plus five shared packages). PostgreSQL is the durable clinical source of truth; tenant access is enforced by both Row-Level Security and application-level authorisation. Media lives in private object storage; realtime sessions (scan pairing, presentation) are temporary and patient-bound; a queue/worker boundary handles slow retryable work; reports are approved immutable snapshots; AI and automatic 3D remain optional derived services with doctor review and full manual fallback.

The schema: `patient` is the longitudinal root; sensitive entities physically store `clinic_id`; clinical roots use immutable versions (approved versions cannot be silently edited; corrections preserve reason and lineage); planned/extracted/damaged/usable/implanted/remaining grafts stay separate; no exact final physical measurement may come from an uncalibrated source.

### The exact decision Haris is being asked to make

- Approve the architecture scope, the managed-service posture, cost controls, and the entitlement (SaaS plan) boundary.
- Approve the schema scope, the ownership model, and the SaaS/entitlement boundaries on data.
- Confirm the open product decisions are either owned or acceptable in their safer interim state.

### Key risks / open items to weigh

- Highest risks flagged for explicit review: shared-schema tenant isolation, service-credential scope, temporary token design, support access, presentation data remanence, local scan drafts on devices, backup/deletion interaction, **Pakistan privacy obligations**, production provider tiers/regions, and the unresolved clinical measurement rules.
- 22 open decisions (§69, §73): Pakistan privacy/medical-record/residency rules; production region and provider service tiers; MFA and session policy; doctor verification; retention, archive recovery, deletion and backup expiry (no permanent deletion until policy approves); export formats and closure timeline; capacity/RPO/RTO; AI vendor and data-use approval; PDF renderer and notification provider selection.
- The architecture deliberately refuses to invent unresolved policy or clinical values — approving it does **not** approve any of the open items; they stay explicitly open.

**Signature:** ☐ Approved · ☐ Approved with notes · ☐ Rejected

Notes: ___________________________________________________________________________

Name: Haris Liaqat ___________________________ Date: ___________________________

---

## DOC-005 — Approve security specification

Source document: `docs/SECURITY.md` (1146 lines)

### What the document establishes

45 security controls with a threat model, proposed defaults and incident gates. Core posture: browser/client input is untrusted; active clinic comes from trusted session context; RLS and server checks both enforce tenant scope; platform users get operational metadata, not routine clinical content; support access is named, approved, scoped, expiring, revocable and audited; service credentials and raw SQL never enter browser code; storage is private with short-lived signed URLs; hash-only tokens; encrypted backups; no single-action deletion. Hard rule: **production patient data is prohibited until the release gate is approved.**

### The exact decision Haris is being asked to make

- Approve the 45 controls, the threat model, the proposed defaults, and the incident gates.
- Approve the product risk position, budget, MVP security baseline, providers, inactive/closure/export policy, and the named residual risks.
- Confirm any blocking controls are explicitly blocking rather than silently waived.

### Key risks / open items to weigh

- Production blockers still open: Pakistan legal/privacy posture (qualified counsel is required and **not yet engaged** — see DOC-010), provider regions/tiers, MFA/session policy, doctor verification, support/share/presentation rules, file-processing controls, retention/deletion, RPO/RTO, and incident notification responsibilities.
- "Required" in the document is a release condition — approving means you accept the release-blocking weight of the P0 controls. "Proposed" items still need approval; "unresolved" items must not be represented as decided.
- Dr Sheraz separately approves doctor integrity, patient-safe disclosure, capture/media and reports; FACE validates shared-device, scan, presentation and incident practices.

**Signature:** ☐ Approved · ☐ Approved with notes · ☐ Rejected

Notes: ___________________________________________________________________________

Name: Haris Liaqat ___________________________ Date: ___________________________

---

## DOC-006 — Approve API specification

Source document: `docs/API_SPEC.md` (1538 lines)

### What the document establishes

A 98-section, implementation-neutral contract: resources and product actions, token classes, error shapes, concurrency and idempotency (idempotency keys on sensitive creates/actions), file limits, session and temporary-grant rules, rate limits, audit, job contracts, and events. It is a design contract, not a claim that endpoints exist. The API style decision is recorded in `docs/adr/adr-005-api-style.md` (trusted server actions for same-repo orchestration; no public external API in MVP).

### The exact decision Haris is being asked to make

- Approve the API scope, the private MVP posture (no public external API), product actions, entitlements, export, deletion, providers, and the unresolved product policy items.
- Confirm the 98-section contract is the authoritative interface for implementation.

### Key risks / open items to weigh

- Open production blockers (§96): final authentication/step-up policy; doctor verification; support and temporary-session policies; report disclosure/share rules; file limits and processing; provider/data-region approval; procedure exception rules; export/retention/deletion policy; Pakistan privacy/legal obligations.
- Idempotency retention periods are proposed (e.g. at least 24 hours for ordinary creates; longer for approvals, report shares, support grants, exports, deletion) but final periods remain unresolved — this affects what happens if a doctor double-taps an approval or a share creation.
- Security must approve authentication, tenant/RBAC/RLS enforcement, token classes, files, support, rate limits and negative tests; privacy/legal must approve Pakistan patient fields, consent, sharing, hosting, export, retention, deletion and notifications.

**Signature:** ☐ Approved · ☐ Approved with notes · ☐ Rejected

Notes: ___________________________________________________________________________

Name: Haris Liaqat ___________________________ Date: ___________________________

---

## DOC-007 — Approve UI/UX guidelines

Source document: `docs/UI_UX_GUIDELINES.md` (1114 lines)

### What the document establishes

The experience specification: information architecture, the 60-screen catalogue, the separation of clinical (internal) from patient-safe surfaces, responsive behaviour, shared-device handling, and accessibility targets (WCAG 2.2 AA for core web and scan workflows). Clinical-safe patterns: the approval component states (Draft → Review required → Doctor approved / Rejected → Amended → Superseded), provisional-AI labelling, disclosure classes, and presentation-mode masking. Shared tokens and components live in `packages/ui` so no app can accidentally render clinical content without the safety labelling.

### The exact decision Haris is being asked to make

- Approve the product personality, information architecture, MVP screen scope, branding bounds, and workflows.
- Confirm the unresolved product decisions are owned or acceptable.

### Key risks / open items to weigh

- Open design decisions (§99): core design tokens and contrast; **clinical terminology and the capture protocol** (needs Dr Sheraz); patient masking; doctor/private boundaries; presentation/report rules; session and shared-device behaviour; device support; accessibility alternatives for canvas/3D/charts/PDF/LED (ACCESSIBILITY-003 — the alternatives exist and are documented, but Dr Sheraz's clinical review of the canvas/3D alternatives and physical-hardware device-matrix items are outstanding); privacy-safe analytics; Pakistan/localisation review.
- Screen-catalogue scope drives build cost directly — approving all 60 screens for MVP commits the build sequence to them.
- Approval requires co-signs: Dr Sheraz (clinical terminology, capture guidance, planning, approval, reports), accessibility review (canvas/3D alternatives), security (masking, shared devices, downloads), privacy/legal (Pakistan patient-facing wording, photography, AI, localisation), engineering (feasibility, supported devices, PDF/LED behaviour).

**Signature:** ☐ Approved · ☐ Approved with notes · ☐ Rejected

Notes: ___________________________________________________________________________

Name: Haris Liaqat ___________________________ Date: ___________________________

---

## DOC-008 — Resolve open product/commercial decisions

Source: the unresolved/open-decision sections of PRD, VISION, ROLE_PERMISSIONS, PRODUCT_PRINCIPLES, USER_FLOWS, SYSTEM_ARCHITECTURE, DATABASE_SCHEMA, SECURITY, API_SPEC, UI_UX_GUIDELINES (summarised above); per `docs/TASKS.md` this task is the last Phase-0 decision point.

### What the document establishes

DOC-008 is the bucket for every open product and commercial decision the other seven documents left unresolved. It is the decision record itself — each decision must be dated, with a named owner and an effective stage.

### The exact decisions Haris is being asked to make

- MVP providers, limits, and entitlements (plan tiers and what each tier includes).
- Onboarding flow for new clinics (manual per the PRD commercial model).
- Export and closure boundaries (what a closing clinic takes, in what format, on what timeline).
- Pilot pricing confirmation — the VISION's PKR 30,000 onboarding + PKR 30,000 monthly is a **founding offer, not permanent global pricing**; per TASKS.md it "remains non-global" even after decision.
- Should-Have scope for the pilot, and any additional pilot clinics beyond FACE Aesthetic Clinic Lahore.
- Baseline metrics, success thresholds, and who the release approvers are.

### Key risks / open items to weigh

- This is the highest-leverage decision set: entitlements, pricing and closure policy are hard to change once clinics are live.
- Do not decide export/closure policy without the privacy/legal review — DOC-010's log explicitly keeps retention/deletion/hosting as open blockers pending qualified counsel.
- Every decision must name an owner, an effective stage, and a due date — "decided later" without those is how this backlog accumulated.
- Nothing here may authorise weaker tenant isolation, non-doctor final approval, default patient access for platform staff, autonomous clinical decisions, false precision, or removal of manual fallback (per the architecture's non-negotiables).

**Signature:** ☐ Approved · ☐ Approved with notes · ☐ Rejected

Notes: ___________________________________________________________________________

Name: Haris Liaqat ___________________________ Date: ___________________________

---

## Phase 0 gate (for reference)

From `docs/TASKS.md` §22: the gate passes when DOC-001–007 and DOC-012 are Done, all P0 decisions have owners, and implementation-blocking open items are either resolved or explicitly keep downstream tasks Not Ready.

*This packet is sign-off material only. It changes nothing until Haris records his explicit decision against each DOC item above.*
