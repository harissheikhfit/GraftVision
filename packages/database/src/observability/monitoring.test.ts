import { describe, expect, it } from "vitest";

import {
  checkDatabase,
  checkJobQueue,
  checkStorage,
  mapReadiness,
  runHealthChecks,
  sanitizeDetail,
  type DatabaseProbePool,
  type HealthProbes,
  type ProbeOutcome,
} from "./monitoring";

function okProbe(outcome: Partial<ProbeOutcome> = {}): () => Promise<ProbeOutcome> {
  return () => Promise.resolve({ healthy: true, latency_ms: 3, ...outcome });
}

function probes(overrides: Partial<HealthProbes> = {}): HealthProbes {
  return {
    database: okProbe(),
    storage: okProbe(),
    jobQueue: okProbe(),
    ...overrides,
  };
}

describe("runHealthChecks", () => {
  it("reports ok for healthy probes", async () => {
    const checks = await runHealthChecks(probes());
    expect(checks.map((check) => check.status)).toEqual(["ok", "ok", "ok"]);
    expect(checks.every((check) => check.alert_worthy === false)).toBe(true);
    expect(checks.every((check) => typeof check.latency_ms === "number")).toBe(true);
  });

  it("maps an injected failure to down with the alert-worthy flag", async () => {
    const checks = await runHealthChecks(
      probes({
        database: () => {
          throw new Error("connection refused");
        },
      }),
    );
    const database = checks.find((check) => check.name === "database");
    expect(database?.status).toBe("down");
    expect(database?.alert_worthy).toBe(true);
    // The other dependencies are unaffected.
    expect(checks.find((check) => check.name === "storage")?.status).toBe("ok");
  });

  it("maps an unhealthy probe result to down without throwing", async () => {
    const checks = await runHealthChecks(probes({ jobQueue: okProbe({ healthy: false }) }));
    const queue = checks.find((check) => check.name === "job_queue");
    expect(queue?.status).toBe("down");
    expect(queue?.alert_worthy).toBe(true);
  });

  it("maps degraded probes without raising an alert", async () => {
    const checks = await runHealthChecks(probes({ storage: okProbe({ degraded: true }) }));
    const storage = checks.find((check) => check.name === "storage");
    expect(storage?.status).toBe("degraded");
    expect(storage?.alert_worthy).toBe(false);
  });

  it("strips non-allowlisted detail keys so no patient fields leak", () => {
    const sanitized = sanitizeDetail({
      queue_depth: 7,
      region: "eu-west",
      patient_id: "123",
      diagnosis: "secret",
      auth_token: "Bearer xyz",
      nested: { clinic_id: "1" },
    });
    expect(sanitized).toEqual({ queue_depth: 7, region: "eu-west" });
    expect("patient_id" in sanitized).toBe(false);
    expect("diagnosis" in sanitized).toBe(false);
    expect("auth_token" in sanitized).toBe(false);
    expect("nested" in sanitized).toBe(false);
  });

  it("drops non-finite numbers from detail", () => {
    expect(sanitizeDetail({ latency_ms: Number.NaN })).toEqual({});
    expect(sanitizeDetail({ latency_ms: Number.POSITIVE_INFINITY })).toEqual({});
    expect(sanitizeDetail(undefined)).toEqual({});
  });

  it("sanitizes detail on the emitted checks", async () => {
    const checks = await runHealthChecks(
      probes({
        database: okProbe({
          detail: { pool_size: 4, patient_name: "Haris" },
        }),
      }),
    );
    const database = checks.find((check) => check.name === "database");
    expect(database?.detail).toEqual({ pool_size: 4 });
  });
});

describe("checkDatabase / checkStorage / checkJobQueue", () => {
  function fakePool(rows: Array<Record<string, number>> = [{ n: 1 }]): DatabaseProbePool {
    return {
      query: <Row>() => Promise.resolve({ rows: rows as unknown as Row[] }),
      totalCount: 4,
      end: () => Promise.resolve(),
    };
  }

  it("checkDatabase returns the {name, status, latency_ms, detail} shape", async () => {
    const check = await checkDatabase(fakePool());
    expect(check.name).toBe("database");
    expect(check.status).toBe("ok");
    expect(typeof check.latency_ms).toBe("number");
    expect(check.detail).toEqual({ pool_size: 4 });
    expect(check.alert_worthy).toBe(false);
  });

  it("checkStorage reports bucket counts with tenant-safe detail", async () => {
    const check = await checkStorage(fakePool([{ bucket_count: 3 }]));
    expect(check.name).toBe("storage");
    expect(check.status).toBe("ok");
    expect(check.detail).toEqual({ record_count: 3 });
  });

  it("checkJobQueue reports depth and degrades above the threshold", async () => {
    const shallow = await checkJobQueue(fakePool([{ depth: 2 }]));
    expect(shallow.name).toBe("job_queue");
    expect(shallow.status).toBe("ok");
    expect(shallow.detail).toEqual({ queue_depth: 2 });

    const deep = await checkJobQueue(fakePool([{ depth: 500 }]));
    expect(deep.status).toBe("degraded");
    expect(deep.alert_worthy).toBe(false);
  });

  it("check functions never throw: a failed probe maps to down", async () => {
    const failing: DatabaseProbePool = {
      query: () => Promise.reject(new Error("connection refused")),
      totalCount: 0,
      end: () => Promise.resolve(),
    };
    const check = await checkDatabase(failing);
    expect(check.status).toBe("down");
    expect(check.alert_worthy).toBe(true);
    expect(check.detail).toEqual({});
  });
});

describe("mapReadiness", () => {
  it("returns 200 with statuses and no detail when all checks pass", async () => {
    const checks = await runHealthChecks(probes());
    const { httpStatus, body } = mapReadiness(checks, "1.2.3");
    expect(httpStatus).toBe(200);
    expect(body.status).toBe("ready");
    expect(body.version).toBe("1.2.3");
    expect(body.checks).toHaveLength(3);
    for (const check of body.checks) {
      expect(check).not.toHaveProperty("detail");
      expect(check).not.toHaveProperty("alert_worthy");
    }
  });

  it("returns 503 when a core dependency is down", async () => {
    const checks = await runHealthChecks(probes({ storage: okProbe({ healthy: false }) }));
    const { httpStatus, body } = mapReadiness(checks, "1.2.3");
    expect(httpStatus).toBe(503);
    expect(body.status).toBe("not_ready");
    expect(body.checks.find((check) => check.name === "storage")?.status).toBe("down");
  });

  it("does not fail core readiness on optional AI/3D outages", async () => {
    const checks = await runHealthChecks(
      probes({
        aiInference: okProbe({ healthy: false }),
        reconstruction3d: () => {
          throw new Error("gpu offline");
        },
      }),
    );
    const ai = checks.find((check) => check.name === "ai_inference");
    const recon = checks.find((check) => check.name === "reconstruction_3d");
    expect(ai?.optional).toBe(true);
    expect(recon?.optional).toBe(true);
    expect(ai?.alert_worthy).toBe(false);

    const { httpStatus, body } = mapReadiness(checks, "1.2.3");
    expect(httpStatus).toBe(200);
    expect(body.status).toBe("ready");
    expect(body.checks.find((check) => check.name === "ai_inference")?.optional).toBe(true);
  });
});
