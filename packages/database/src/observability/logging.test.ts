import { describe, expect, it } from "vitest";

import {
  CIRCULAR_REFERENCE,
  REDACTED,
  REDACTED_ERROR,
  createLogger,
  redactLogData,
} from "./logging";

describe("redactLogData", () => {
  it("redacts bearer tokens, sk- keys, JWTs, and 64-hex tokens from strings", () => {
    const redacted = redactLogData({
      authorization: "Bearer abcdef123456",
      apiKey: "sk-live-0123456789abcdef",
      identity:
        "eyJhbGciOiJIUzI1NiJ9.eyJzdWIiOiIxMjM0In0.SflKxwRJSMeKKF2QT4fwpMeJf36POk6yJV_adQssw5c",
      sessionHash: "a3f5c7e9b1d2f4a6c8e0b2d4f6a8c0e2b4d6f8a0c2e4b6d8f0a2c4e6b8d0f1a3",
      plain: "nothing sensitive here",
    }) as Record<string, string>;

    expect(redacted.authorization).toBe(REDACTED);
    expect(redacted.apiKey).toBe(REDACTED);
    expect(redacted.identity).toBe(REDACTED);
    expect(redacted.sessionHash).toBe(REDACTED);
    expect(redacted.plain).toBe("nothing sensitive here");
  });

  it("redacts whole values for keys matching the sensitive pattern", () => {
    const redacted = redactLogData({
      access_token: "some-token-value",
      clientSecret: "hunter2",
      db_password: "s3cr3t",
      user_ssn: "123-45-6789",
      clinicalSummary: "should be hidden",
      nested: { refreshToken: "abc", ok: true },
    }) as Record<string, unknown>;

    expect(redacted.access_token).toBe(REDACTED);
    expect(redacted.clientSecret).toBe(REDACTED);
    expect(redacted.db_password).toBe(REDACTED);
    expect(redacted.user_ssn).toBe(REDACTED);
    expect(redacted.clinicalSummary).toBe(REDACTED);
    expect((redacted.nested as Record<string, unknown>).refreshToken).toBe(REDACTED);
    expect((redacted.nested as Record<string, unknown>).ok).toBe(true);
  });

  it("redacts clinical-field denylist keys at any depth", () => {
    const redacted = redactLogData({
      consultation: {
        diagnosis: "androgenetic alopecia",
        doctor_note: "patient advised",
        scan_image: "s3://bucket/key",
        report_content: { blocks: ["..."] },
        graftCount: 2500,
      },
      list: [{ patientNote: "x" }, { safe: 1 }],
    }) as Record<string, Record<string, unknown>>;

    const consultation = redacted.consultation as Record<string, unknown>;
    expect(consultation.diagnosis).toBe(REDACTED);
    expect(consultation.doctor_note).toBe(REDACTED);
    expect(consultation.scan_image).toBe(REDACTED);
    expect(consultation.report_content).toBe(REDACTED);
    expect(consultation.graftCount).toBe(2500);
    const list = redacted.list as unknown as Array<Record<string, unknown>>;
    expect(list[0]?.patientNote).toBe(REDACTED);
    expect(list[1]?.safe).toBe(1);
  });

  it("handles circular references without throwing", () => {
    const circular: Record<string, unknown> = { name: "loop" };
    circular.self = circular;
    const redacted = redactLogData(circular) as Record<string, unknown>;
    expect(redacted.name).toBe("loop");
    expect(redacted.self).toBe(CIRCULAR_REFERENCE);
  });

  it("never throws: unexpected input becomes [REDACTED-ERROR]", () => {
    const evil = {
      get boom(): unknown {
        throw new Error("getter exploded");
      },
    };
    expect(redactLogData(evil)).toBe(REDACTED_ERROR);
    expect(redactLogData(() => "function")).toBe(REDACTED);
    expect(redactLogData(10n)).toBe("10");
    expect(redactLogData(undefined)).toBeUndefined();
  });

  it("leaves operational scalars untouched", () => {
    expect(redactLogData({ count: 3, ok: true, missing: null })).toEqual({
      count: 3,
      ok: true,
      missing: null,
    });
  });
});

describe("createLogger", () => {
  it("emits structured JSON with the propagated correlation id", () => {
    const lines: string[] = [];
    const logger = createLogger("backup-worker", {
      sink: (line) => {
        lines.push(line);
      },
    });
    const child = logger.withCorrelation("corr-123");

    child.info({
      event: "backup.completed",
      message: "backup finished",
      clinicId: "clinic-1",
      data: { bytes: 42 },
    });

    expect(lines).toHaveLength(1);
    const record = JSON.parse(lines[0] ?? "") as Record<string, unknown>;
    expect(record.service).toBe("backup-worker");
    expect(record.correlation_id).toBe("corr-123");
    expect(record.level).toBe("info");
    expect(record.event).toBe("backup.completed");
    expect(record.clinic_id).toBe("clinic-1");
    expect(typeof record.ts).toBe("string");
  });

  it("propagates the parent correlation id to children by default", () => {
    const lines: string[] = [];
    const logger = createLogger("svc", {
      sink: (line) => {
        lines.push(line);
      },
    });
    const child = logger.withCorrelation(logger.correlationId);
    child.warn({ event: "w", message: "m" });
    const record = JSON.parse(lines[0] ?? "") as Record<string, unknown>;
    expect(record.correlation_id).toBe(logger.correlationId);
  });

  it("redacts data before it reaches the sink and never throws", () => {
    const lines: string[] = [];
    const logger = createLogger("svc", {
      sink: (line) => {
        lines.push(line);
      },
    });
    const circular: Record<string, unknown> = {};
    circular.self = circular;

    expect(() => {
      logger.error({
        event: "job.failed",
        message: "failed",
        data: {
          password: "hunter2",
          diagnosis: "secret",
          token_value: "Bearer xyz",
          circular,
        },
      });
    }).not.toThrow();

    const record = JSON.parse(lines[0] ?? "") as {
      data: Record<string, unknown>;
    };
    expect(record.data.password).toBe(REDACTED);
    expect(record.data.diagnosis).toBe(REDACTED);
    expect(record.data.token_value).toBe(REDACTED);
    expect((record.data.circular as Record<string, unknown>).self).toBe(CIRCULAR_REFERENCE);
  });

  it("replaces unserializable redaction failures with [REDACTED-ERROR]", () => {
    const lines: string[] = [];
    const logger = createLogger("svc", {
      sink: (line) => {
        lines.push(line);
      },
    });
    const evil = {
      get boom(): unknown {
        throw new Error("nope");
      },
    };
    expect(() => {
      logger.info({ event: "e", message: "m", data: evil });
    }).not.toThrow();
    const record = JSON.parse(lines[0] ?? "") as Record<string, unknown>;
    expect(record.data).toBe(REDACTED_ERROR);
  });

  it("rejects invalid levels and empty service names", () => {
    const logger = createLogger("svc", { sink: () => {} });
    expect(() => {
      logger.log("verbose" as never, { event: "e", message: "m" });
    }).toThrowError(/Invalid log level/);
    expect(() => createLogger("  ")).toThrowError(/service name/);
  });

  it("a throwing sink does not corrupt the logger contract", () => {
    const logger = createLogger("svc", {
      sink: () => {
        throw new Error("sink down");
      },
    });
    // The sink itself may throw (caller's problem); redaction still ran.
    expect(() => {
      logger.info({ event: "e", message: "m", data: { password: "x" } });
    }).toThrowError(/sink down/);
    expect(typeof logger.info).toBe("function");
  });
});
