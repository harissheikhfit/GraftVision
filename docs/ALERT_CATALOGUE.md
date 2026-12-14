# Alert Catalogue (OBSERVE-002)

Operational alerts for the GraftVision platform. Every alert carries only
tenant-safe metadata (counts, latencies, clinic ids) — never patient or
clinical content. Alert payloads are built from the OBSERVE-002 health
checks and the OBSERVE-004 backup ledgers.

Severity: **P1** page immediately · **P2** investigate within the business
day · **P3** review in the weekly ops pass.

| Alert | Signal | Severity | Owner | Runbook |
|---|---|---|---|---|
| `DatabaseDown` | readiness `database` check `down` for 2 consecutive probes | P1 | Platform owner / on-call | `docs/runbooks/database-down.md` — fail over per provider runbook; readiness returns 503 meanwhile |
| `StorageDown` | readiness `storage` check `down` for 2 consecutive probes | P1 | Platform owner / on-call | `docs/runbooks/storage-down.md` — verify bucket catalog; uploads pause, reads serve cached manifests |
| `RenderQueueBacklog` | `job_queue` depth > 100 for 15 minutes (`degraded` state) | P2 | Platform owner | `docs/runbooks/queue-backlog.md` — scale render workers; no new PDF requests until depth recovers |
| `BackupConsecutiveFailures` | `clinic_backup_status.consecutive_failures >= 3` for any clinic | P1 | Platform owner | `docs/runbooks/backup-failure.md` — inspect `backup_event.error_code` (`BACKUP_STORAGE_UNREACHABLE`, `BACKUP_CHECKSUM_MISMATCH`, `BACKUP_TIMEOUT`); coverage % keeps decaying inside the retention window |
| `WebhookIngestionFailures` | webhook receiver 5xx rate > 5% over 10 minutes | P2 | Platform owner | `docs/runbooks/webhook-ingestion.md` — check receiver logs (redacted), replay dead-letter queue |
| `SuspendedClinicLoginSpike` | login attempts for `suspended` clinics > 20/hour | P2 | Platform owner | `docs/runbooks/suspended-login-spike.md` — confirm suspension holds; investigate credential-stuffing pattern |

## Routing

- P1 → page the on-call platform owner immediately; P2 → ops channel;
  P3 → weekly review.
- AI/3D probe outages (`ai_inference`, `reconstruction_3d`) are
  **optional**: they degrade the readiness body but never page and never
  fail core readiness.

## Notes

- Alert thresholds are operational policy, not clinical policy: they live
  here and in the runbooks, not in the clinical-rule registry.
- Backup alerting reads `clinic_backup_status` (owner overview shows the
  same coverage %); restore drills do not page.
