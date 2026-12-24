import "server-only";

import { createDatabasePool } from "../server";

/**
 * OBSERVE-002 — error/job/queue/storage/database monitoring.
 *
 * Health probes are injectable (constructor/factory arguments) so tests can
 * inject failures without any real network access. Every probe outcome
 * carries tenant-safe metadata only: `sanitizeDetail` keeps an explicit
 * allowlist of operational keys (counts, sizes, latencies) and drops
 * everything else, so patient content can never leak into a health
 * response, log line, or alert payload.
 *
 * AI/3D probes are optional: their outages degrade the readiness body but
 * never fail core readiness (see `mapReadiness`).
 */

export type DependencyStatus = "ok" | "degraded" | "down";

export interface ProbeOutcome {
  readonly healthy: boolean;
  readonly degraded?: boolean;
  readonly latency_ms?: number;
  readonly detail?: Record<string, unknown>;
}

export type HealthProbe = () => Promise<ProbeOutcome>;

export interface HealthProbes {
  readonly database: HealthProbe;
  readonly storage: HealthProbe;
  readonly jobQueue: HealthProbe;
  readonly aiInference?: HealthProbe;
  readonly reconstruction3d?: HealthProbe;
}

export interface DependencyCheck {
  readonly name: string;
  readonly status: DependencyStatus;
  readonly latency_ms: number;
  /** AI/3D probes are optional: a down optional probe never fails readiness. */
  readonly optional: boolean;
  readonly alert_worthy: boolean;
  readonly detail: Record<string, string | number | boolean | null>;
}

/**
 * Tenant-safe detail keys: operational metadata only. Anything else —
 * patient identifiers, clinical content, tokens — is dropped.
 */
const TENANT_SAFE_DETAIL_KEYS: ReadonlySet<string> = new Set([
  "queue_depth",
  "record_count",
  "object_count",
  "storage_bytes",
  "latency_ms",
  "pool_size",
  "region",
  "version",
  "pending_jobs",
  "failed_jobs_24h",
  "consecutive_failures",
  "uptime_seconds",
]);

function isScalar(value: unknown): value is string | number | boolean | null {
  return (
    value === null ||
    typeof value === "string" ||
    typeof value === "boolean" ||
    (typeof value === "number" && Number.isFinite(value))
  );
}

export function sanitizeDetail(
  detail: Record<string, unknown> | undefined,
): Record<string, string | number | boolean | null> {
  if (detail === undefined || detail === null || typeof detail !== "object") {
    return {};
  }
  const sanitized: Record<string, string | number | boolean | null> = {};
  for (const key of Object.keys(detail)) {
    if (!TENANT_SAFE_DETAIL_KEYS.has(key)) {
      continue;
    }
    const value = detail[key];
    if (isScalar(value)) {
      sanitized[key] = value;
    }
  }
  return sanitized;
}

function isOptionalProbe(name: string): boolean {
  return name === "ai_inference" || name === "reconstruction_3d";
}

function finiteLatency(value: unknown, fallback: number): number {
  return typeof value === "number" && Number.isFinite(value)
    ? Math.max(0, Math.round(value))
    : fallback;
}

function toCheck(name: string, outcome: ProbeOutcome, elapsedMs: number): DependencyCheck {
  const optional = isOptionalProbe(name);
  const status: DependencyStatus =
    outcome.healthy === true ? (outcome.degraded === true ? "degraded" : "ok") : "down";
  return {
    name,
    status,
    latency_ms: finiteLatency(outcome.latency_ms, elapsedMs),
    optional,
    alert_worthy: status === "down" && !optional,
    detail: sanitizeDetail(outcome.detail),
  };
}

async function runProbe(name: string, probe: HealthProbe): Promise<DependencyCheck> {
  const started = Date.now();
  try {
    return toCheck(name, await probe(), Date.now() - started);
  } catch {
    const optional = isOptionalProbe(name);
    return {
      name,
      status: "down",
      latency_ms: Date.now() - started,
      optional,
      alert_worthy: !optional,
      detail: {},
    };
  }
}

/** Runs every configured probe and returns one check per dependency. */
export async function runHealthChecks(probes: HealthProbes): Promise<DependencyCheck[]> {
  const entries: Array<[string, HealthProbe | undefined]> = [
    ["database", probes.database],
    ["storage", probes.storage],
    ["job_queue", probes.jobQueue],
    ["ai_inference", probes.aiInference],
    ["reconstruction_3d", probes.reconstruction3d],
  ];
  const checks: DependencyCheck[] = [];
  for (const [name, probe] of entries) {
    if (probe === undefined) {
      continue;
    }
    checks.push(await runProbe(name, probe));
  }
  return checks;
}

export interface ReadinessCheckBody {
  readonly name: string;
  readonly status: DependencyStatus;
  readonly latency_ms: number;
  readonly optional: boolean;
}

export interface ReadinessBody {
  readonly status: "ready" | "not_ready";
  readonly version: string;
  readonly checks: ReadonlyArray<ReadinessCheckBody>;
}

/**
 * Maps dependency checks to an HTTP readiness response. The body carries
 * dependency statuses but NO detail payloads, so nothing sensitive can
 * leak through the public health endpoint. Optional (AI/3D) outages never
 * fail core readiness.
 */
export function mapReadiness(
  checks: ReadonlyArray<DependencyCheck>,
  version: string,
): { httpStatus: 200 | 503; body: ReadinessBody } {
  const failing = checks.some((check) => check.status === "down" && !check.optional);
  return {
    httpStatus: failing ? 503 : 200,
    body: {
      status: failing ? "not_ready" : "ready",
      version,
      checks: checks.map((check) => ({
        name: check.name,
        status: check.status,
        latency_ms: check.latency_ms,
        optional: check.optional,
      })),
    },
  };
}

/** Queue depth above which the job queue reports degraded (local heuristic). */
export const QUEUE_DEPTH_DEGRADED_THRESHOLD = 100;

export interface DefaultProbes extends HealthProbes {
  /** Releases the shared database pool. */
  close(): Promise<void>;
}

export interface DatabaseProbePool {
  query<Row>(text: string, values?: readonly unknown[]): Promise<{ rows: Row[] }>;
  readonly totalCount: number;
  end(): Promise<void>;
}

async function databaseOutcome(pool: DatabaseProbePool): Promise<ProbeOutcome> {
  const started = Date.now();
  await pool.query("select 1");
  return {
    healthy: true,
    latency_ms: Date.now() - started,
    detail: { pool_size: pool.totalCount },
  };
}

async function storageOutcome(pool: DatabaseProbePool): Promise<ProbeOutcome> {
  const started = Date.now();
  const { rows } = await pool.query<{ bucket_count: number }>(
    "select count(*)::int as bucket_count from storage.buckets",
  );
  return {
    healthy: true,
    latency_ms: Date.now() - started,
    detail: { record_count: rows[0]?.bucket_count ?? 0 },
  };
}

async function jobQueueOutcome(pool: DatabaseProbePool): Promise<ProbeOutcome> {
  const started = Date.now();
  const { rows } = await pool.query<{ depth: number }>(
    "select count(*)::int as depth from public.report_pdf_job where status in ('queued', 'running')",
  );
  const depth = rows[0]?.depth ?? 0;
  return {
    healthy: true,
    degraded: depth > QUEUE_DEPTH_DEGRADED_THRESHOLD,
    latency_ms: Date.now() - started,
    detail: { queue_depth: depth },
  };
}

/**
 * Database connectivity check: returns {name, status, latency_ms, detail}
 * with tenant-safe metadata only (pool size). Never throws: a failed probe
 * maps to status 'down'.
 */
export async function checkDatabase(pool: DatabaseProbePool): Promise<DependencyCheck> {
  return runProbe("database", () => databaseOutcome(pool));
}

/**
 * Storage control-plane check: bucket catalog reachability, counts only.
 * Never throws.
 */
export async function checkStorage(pool: DatabaseProbePool): Promise<DependencyCheck> {
  return runProbe("storage", () => storageOutcome(pool));
}

/**
 * Job-queue check: render-queue depth; degraded above the local threshold.
 * Never throws.
 */
export async function checkJobQueue(pool: DatabaseProbePool): Promise<DependencyCheck> {
  return runProbe("job_queue", () => jobQueueOutcome(pool));
}

/**
 * Production probes used by the readiness route. The storage probe checks
 * the storage control-plane catalog and the job-queue probe reports the
 * render-queue depth; both return tenant-safe metadata only.
 */
export function createDefaultProbes(values?: NodeJS.ProcessEnv): DefaultProbes {
  const pool = createDatabasePool(values);

  return {
    database: () => databaseOutcome(pool),
    storage: () => storageOutcome(pool),
    jobQueue: () => jobQueueOutcome(pool),
    close: () => pool.end(),
  };
}
