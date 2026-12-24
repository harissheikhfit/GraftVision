import "server-only";

import { randomUUID } from "node:crypto";

import { DatabaseBoundaryError } from "../server";

/**
 * OBSERVE-001 — structured logging with a redaction contract.
 *
 * Every log line is a single JSON object with the fields
 * {ts, level, service, correlation_id, clinic_id?, actor_type?, event,
 * message, data?}. The `data` payload is passed through `redactLogData`
 * before it is ever serialized, so tokens, secrets, and patient clinical
 * content can never reach a log sink.
 *
 * REDACTION CONTRACT:
 * - Keys matching /token|secret|password|ssn|clinical/i are fully redacted.
 * - Keys matching the clinical-field denylist (/diagnosis/i, /note/i,
 *   /image/i, /report_content/i) are fully redacted.
 * - String values are scanned for token shapes (Bearer credentials,
 *   sk- API keys, JWTs, 64-hex token hashes) and the matched substrings
 *   are replaced with [REDACTED].
 * - Redaction is recursive over objects and arrays; circular references
 *   become [CIRCULAR].
 * - Logging never throws on redaction: any unexpected input replaces the
 *   whole `data` payload with [REDACTED-ERROR].
 */

export type LogLevel = "debug" | "info" | "warn" | "error";

export interface LogEventFields {
  readonly event: string;
  readonly message: string;
  readonly correlationId?: string;
  readonly clinicId?: string;
  readonly actorType?: string;
  readonly data?: unknown;
}

export interface StructuredLogRecord {
  readonly ts: string;
  readonly level: LogLevel;
  readonly service: string;
  readonly correlation_id: string;
  readonly clinic_id?: string;
  readonly actor_type?: string;
  readonly event: string;
  readonly message: string;
  readonly data?: unknown;
}

export const REDACTED = "[REDACTED]";
export const REDACTED_ERROR = "[REDACTED-ERROR]";
export const CIRCULAR_REFERENCE = "[CIRCULAR]";

const LOG_LEVELS: ReadonlySet<string> = new Set(["debug", "info", "warn", "error"]);

/** Any key carrying one of these patterns is fully redacted. */
const SENSITIVE_KEY_PATTERN = /token|secret|password|ssn|clinical/i;

/** Clinical-content field denylist: patient data must never reach logs. */
const CLINICAL_FIELD_PATTERNS: ReadonlyArray<RegExp> = [
  /diagnosis/i,
  /note/i,
  /image/i,
  /report_content/i,
];

/** Token shapes redacted from inside string values. */
const TOKEN_VALUE_PATTERNS: ReadonlyArray<RegExp> = [
  /\bBearer\s+[A-Za-z0-9\-._~+/]+={0,2}\b/gi,
  /\bsk-[A-Za-z0-9_-]{16,}\b/g,
  /\beyJ[A-Za-z0-9_-]+\.[A-Za-z0-9_-]*\.[A-Za-z0-9_-]+\b/g,
  /\b[0-9a-fA-F]{64}\b/g,
];

function isSensitiveKey(key: string): boolean {
  if (SENSITIVE_KEY_PATTERN.test(key)) {
    return true;
  }
  return CLINICAL_FIELD_PATTERNS.some((pattern) => pattern.test(key));
}

function redactString(value: string): string {
  let redacted = value;
  for (const pattern of TOKEN_VALUE_PATTERNS) {
    pattern.lastIndex = 0;
    redacted = redacted.replace(pattern, REDACTED);
  }
  return redacted;
}

function redactValue(value: unknown, seen: WeakSet<object>): unknown {
  if (value === null || value === undefined) {
    return value;
  }
  const valueType = typeof value;
  if (valueType === "boolean" || valueType === "number") {
    return value;
  }
  if (valueType === "bigint") {
    return (value as bigint).toString();
  }
  if (valueType === "string") {
    return redactString(value as string);
  }
  if (valueType === "function" || valueType === "symbol") {
    return REDACTED;
  }
  const objectValue = value as Record<string, unknown>;
  if (seen.has(objectValue)) {
    return CIRCULAR_REFERENCE;
  }
  seen.add(objectValue);
  try {
    if (objectValue instanceof Date) {
      return objectValue.toISOString();
    }
    if (Array.isArray(objectValue)) {
      return objectValue.map((item) => redactValue(item, seen));
    }
    const redacted: Record<string, unknown> = {};
    for (const key of Object.keys(objectValue)) {
      redacted[key] = isSensitiveKey(key) ? REDACTED : redactValue(objectValue[key], seen);
    }
    return redacted;
  } finally {
    seen.delete(objectValue);
  }
}

/**
 * Recursively redacts a log payload per the redaction contract. Never
 * throws: on unexpected input the whole payload becomes [REDACTED-ERROR].
 */
export function redactLogData(value: unknown): unknown {
  try {
    return redactValue(value, new WeakSet());
  } catch {
    return REDACTED_ERROR;
  }
}

export type LogSink = (line: string) => void;

const defaultSink: LogSink = (line: string) => {
  process.stdout.write(`${line}\n`);
};

export interface Logger {
  readonly service: string;
  readonly correlationId: string;
  log(level: LogLevel, fields: LogEventFields): void;
  debug(fields: LogEventFields): void;
  info(fields: LogEventFields): void;
  warn(fields: LogEventFields): void;
  error(fields: LogEventFields): void;
  /** Returns a child logger that propagates the given correlation id. */
  withCorrelation(correlationId: string): Logger;
}

export interface CreateLoggerOptions {
  readonly sink?: LogSink;
  readonly correlationId?: string;
}

function assertLogLevel(level: string): asserts level is LogLevel {
  if (!LOG_LEVELS.has(level)) {
    throw new DatabaseBoundaryError(`Invalid log level: ${level}.`);
  }
}

function buildRecord(
  service: string,
  correlationId: string,
  level: LogLevel,
  fields: LogEventFields,
): StructuredLogRecord {
  const record: StructuredLogRecord = {
    ts: new Date().toISOString(),
    level,
    service,
    correlation_id: fields.correlationId ?? correlationId,
    ...(fields.clinicId !== undefined ? { clinic_id: fields.clinicId } : {}),
    ...(fields.actorType !== undefined ? { actor_type: fields.actorType } : {}),
    event: fields.event,
    message: fields.message,
    data: fields.data === undefined ? undefined : redactLogData(fields.data),
  };
  return record;
}

export function createLogger(service: string, options: CreateLoggerOptions = {}): Logger {
  if (typeof service !== "string" || service.trim() === "") {
    throw new DatabaseBoundaryError("Logger service name must be a non-empty string.");
  }
  const sink = options.sink ?? defaultSink;
  const correlationId = options.correlationId ?? randomUUID();

  const emit = (level: LogLevel, fields: LogEventFields): void => {
    assertLogLevel(level);
    let line: string;
    try {
      line = JSON.stringify(buildRecord(service, correlationId, level, fields));
    } catch {
      // JSON.stringify can only fail here on a pathological redacted
      // value; emit a minimal record rather than throwing.
      line = JSON.stringify({
        ts: new Date().toISOString(),
        level,
        service,
        correlation_id: fields.correlationId ?? correlationId,
        event: fields.event,
        message: fields.message,
        data: REDACTED_ERROR,
      });
    }
    sink(line);
  };

  const logger: Logger = {
    service,
    correlationId,
    log: emit,
    debug: (fields) => {
      emit("debug", fields);
    },
    info: (fields) => {
      emit("info", fields);
    },
    warn: (fields) => {
      emit("warn", fields);
    },
    error: (fields) => {
      emit("error", fields);
    },
    withCorrelation: (nextCorrelationId: string) =>
      createLogger(service, { sink, correlationId: nextCorrelationId }),
  };
  return logger;
}
