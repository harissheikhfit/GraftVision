# Graft Planning Guide

Covers `GRAFT-001` (transparent graft-plan domain) and `GRAFT-002` (planning UI).
Concepts only — this guide describes how the product records graft plans; it is
not clinical advice and makes no claim about graft survival or outcomes.

## What a graft plan is

A graft plan is a **doctor-authored, versioned estimate** of how many grafts
each scalp zone may need. Every plan carries the mandatory label:

> Preliminary graft plan — requires formal doctor approval.

Plans are never final until a doctor formally approves them through the
approval domain (`APPROVAL-002`); the planning UI cannot grant final approval.

## Zone calculation (GRAFT-001)

Each zone records:

- The scalp-region version it was measured from (`REGION-001`), and optionally
  the measurement version (`MEASURE-001`) and hairline-design version
  (`HAIRLINE-001`) used as context.
- Area in cm² and density in grafts per cm².
- The calculation formula. The only supported formula is
  `area_times_density_v1`: **estimate = round(area cm² × density grafts/cm²)**.
  The server recomputes every estimate from the recorded area and density; the
  stored estimate is always the server's, never a client-supplied number.
- A graft range (low–high) supplied by the doctor.
- An optional doctor adjustment with a **mandatory written reason**. The
  adjusted value overrides the computed estimate only when the reason is
  recorded.

The plan also records a donor note and, when the doctor provides one, an
estimated donor capacity in grafts.

## Plan lifecycle

- Plans are **immutable versions**: saving creates a new version; nothing is
  ever rewritten.
- A plan becomes **stale** when an underlying region, measurement, or hairline
  version changes after the plan was written. Stale plans are blocked from
  presentation and approval; they record which change triggered staleness.
- A stale plan cannot be edited — the doctor starts a new plan instead.
- Saves require the expected revision (concurrency protection) and an
  idempotency key, and are allowed only for a verified doctor in the clinic.

## Planning UI rules (GRAFT-002)

- The zone table always shows the formula, the computed estimate, the range,
  the effective value, and any adjustment reason.
- Adjustments require a reason; the UI refuses to save without one.
- The patient-safe summary candidate shows **planned grafts only**, labeled
  "Planned grafts (not actual)". Actual transplanted counts are recorded
  separately after the procedure and are never shown in planning.
- Stale plans show a blocking warning and disable editing; conflicts show an
  error banner; only a verified doctor may author or adjust plans.

## Audit

Every version and every invalidation writes audit events
(`graft.plan_version_created`, `graft.plan_invalidated`) with the full clinical
context, so the complete history of a plan is always reconstructable.
