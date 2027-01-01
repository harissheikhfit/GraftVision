/**
 * SECURITY-003 — In-repo secret pattern scanner.
 *
 * A dependency-free pre-commit/verify helper. The authoritative scan is
 * gitleaks with `.gitleaks.toml` (CI gate); this module gives the verify
 * script and unit tests a deterministic pattern engine, including seeded
 * positive/negative fixtures.
 */

export const SECRET_PATTERNS = [
  {
    id: "aws-access-key",
    description: "AWS access key id",
    regex: /\bAKIA[0-9A-Z]{16}\b/,
  },
  {
    id: "private-key-block",
    description: "PEM private key material",
    regex: /-----BEGIN (?:RSA |EC |DSA |OPENSSH )?PRIVATE KEY-----/,
  },
  {
    id: "github-token",
    description: "GitHub personal access token",
    regex: /\bghp_[A-Za-z0-9]{20,}\b/,
  },
  {
    id: "stripe-live-key",
    description: "Stripe live secret key",
    regex: /\bsk_live_[A-Za-z0-9]{16,}\b/,
  },
  {
    id: "supabase-secret-key",
    description: "Supabase secret key",
    regex: /\bsb_secret_[A-Za-z0-9_-]{20,}\b/,
  },
  {
    id: "generic-secret-assignment",
    description: "High-entropy secret assignment",
    regex: /(api[_-]?key|secret|token|password)\s*[:=]\s*['"][A-Za-z0-9+/=_-]{24,}['"]/i,
  },
];

export function scanTextForSecrets(text, filePath = "<input>") {
  const findings = [];
  const lines = text.split("\n");
  for (const pattern of SECRET_PATTERNS) {
    // Fresh regex state per pattern (no /g/ flag reuse issues).
    for (let index = 0; index < lines.length; index += 1) {
      if (pattern.regex.test(lines[index])) {
        findings.push({
          patternId: pattern.id,
          description: pattern.description,
          file: filePath,
          line: index + 1,
        });
        break;
      }
    }
  }
  return findings;
}

/**
 * Seeded positive fixture: every pattern must fire on this input.
 * Values are assembled at runtime so the fake credentials never appear as
 * literals in source, where external secret scanners would flag them.
 */
export const SEEDED_SECRET_FIXTURE = [
  `aws_key = ${"AKIA"}IOSFODNN7EXAMPLE`,
  `-----BEGIN ${"RSA"} PRIVATE KEY-----`,
  `token = ${"ghp_"}abcdefghijklmnopqrstuvwx`,
  `stripe = ${"sk_live_"}abcdefghijklmnopqrstuvwx`,
  `supabase = ${"sb_secret_"}abcdefghijklmnopqrstuvwx`,
  'password = "correct-horse-battery-staple-99"',
].join("\n");

/** Seeded negative fixture: synthetic placeholders must NOT fire. */
export const CLEAN_FIXTURE = [
  "publishable_key = synthetic-local-publishable-key",
  "signing_key_name = APPLICATION_SESSION_SIGNING_KEY",
  "token = <redacted>",
  "password = synthetic-password-1",
].join("\n");
