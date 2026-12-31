"use client";

import "./owner-console.css";

/**
 * PLATFORM-002 — platform owner dashboard.
 *
 * Dark owner-console surface (Fintrixity-inspired): sidebar, KPI cards,
 * usage charts, and the per-clinic operational table. The console theme is
 * scoped to `owner-console.css`; the shared `@graftvision/ui` package is
 * untouched.
 *
 * Operational metadata only — no patient, consultation, report, or scan
 * content is rendered here by construction: the view model carries no
 * such fields.
 */

export interface ClinicOverviewCard {
  readonly clinicId: string;
  readonly name: string;
  readonly clinicCode: string;
  readonly status: string;
  readonly subscriptionStatus: string | null;
  readonly planCode: string | null;
  readonly planName: string | null;
  readonly billingPeriod: string | null;
  readonly onboardingStage: string | null;
  readonly doctorCount: number | null;
  readonly maxDoctors: number | null;
  readonly patientCount: number | null;
  readonly maxPatients: number | null;
  readonly reportsGenerated: number | null;
  readonly maxConsultationsPerMonth: number | null;
  readonly dataVolumeBytes: string | null;
  readonly maxStorageBytes: string | null;
  readonly backupCoveragePct: string | null;
  readonly lastSuccessfulBackupAt: string | null;
  readonly graceUntil: string | null;
  readonly daysUntilPeriodEnd: number | null;
}

export interface OwnerDashboardProps {
  readonly clinics: readonly ClinicOverviewCard[];
  readonly onGrantAccess?: (clinicId: string) => void;
  readonly onSuspendAccess?: (clinicId: string) => void;
  readonly onBlockAccess?: (clinicId: string) => void;
  readonly onReactivateAccess?: (clinicId: string) => void;
}

function formatBytes(bytes: string | null): string {
  if (bytes === null) return "—";
  const value = Number(bytes);
  if (!Number.isFinite(value) || value < 0) return "—";
  if (value >= 1099511627776) return `${(value / 1099511627776).toFixed(1)} TB`;
  if (value >= 1073741824) return `${(value / 1073741824).toFixed(1)} GB`;
  if (value >= 1048576) return `${(value / 1048576).toFixed(1)} MB`;
  return `${value} B`;
}

function formatLimit(used: number | null, limit: number | null, unit: string): string {
  if (used === null && limit === null) return "—";
  return `${used ?? "—"} / ${limit ?? "—"} ${unit}`;
}

function backupLabel(coveragePct: string | null): string {
  if (coveragePct === null) return "Never backed up";
  return `${coveragePct}% coverage`;
}

function planLabel(clinic: ClinicOverviewCard): string {
  const parts: string[] = [];
  if (clinic.planName) {
    parts.push(clinic.planCode ? `${clinic.planName} (${clinic.planCode})` : clinic.planName);
  }
  if (clinic.billingPeriod) parts.push(clinic.billingPeriod);
  return parts.length > 0 ? parts.join(" · ") : "No plan assigned";
}

function paymentLabel(clinic: ClinicOverviewCard): string {
  const parts: string[] = [clinic.subscriptionStatus ?? "no subscription"];
  if (clinic.graceUntil) parts.push(`grace until ${clinic.graceUntil}`);
  if (clinic.daysUntilPeriodEnd !== null) {
    parts.push(
      clinic.daysUntilPeriodEnd >= 0
        ? `${clinic.daysUntilPeriodEnd} days left in period`
        : `${-clinic.daysUntilPeriodEnd} days past period end`,
    );
  }
  return parts.join(" · ");
}

function pillClass(status: string): string {
  if (status === "active") return "oc-pill oc-pill--active";
  if (status === "suspended") return "oc-pill oc-pill--suspended";
  if (status === "blocked") return "oc-pill oc-pill--blocked";
  if (status === "inactive") return "oc-pill oc-pill--inactive";
  return "oc-pill oc-pill--unknown";
}

function usagePercentage(used: number | null, limit: number | null): number | null {
  if (used === null || limit === null || limit <= 0 || used < 0) return null;
  return Math.min(100, Math.round((used / limit) * 100));
}

function needsAttention(clinic: ClinicOverviewCard): boolean {
  return (
    clinic.status === "suspended" ||
    clinic.status === "blocked" ||
    clinic.subscriptionStatus === "grace" ||
    clinic.subscriptionStatus === "past_due" ||
    clinic.subscriptionStatus === "suspended"
  );
}

const DONUT_COLORS = ["#ff5c1c", "#60a5fa", "#34d399", "#fbbf24", "#a78bfa", "#f472b6"];

function PlanMixDonut({ clinics }: { readonly clinics: readonly ClinicOverviewCard[] }) {
  const groups = new Map<string, number>();
  for (const clinic of clinics) {
    const key = clinic.planName ?? "No plan";
    groups.set(key, (groups.get(key) ?? 0) + 1);
  }
  const entries = [...groups.entries()];
  const total = entries.reduce((sum, [, count]) => sum + count, 0);
  if (total === 0) return <p className="oc-chart-empty">No plan data yet.</p>;

  const radius = 54;
  const circumference = 2 * Math.PI * radius;
  let offset = 0;
  const segments = entries.map(([plan, count], index) => {
    const length = (count / total) * circumference;
    const segment = (
      <circle
        key={plan}
        cx="70"
        cy="70"
        r={radius}
        fill="none"
        stroke={DONUT_COLORS[index % DONUT_COLORS.length]}
        strokeWidth="18"
        strokeDasharray={`${length} ${circumference - length}`}
        strokeDashoffset={-offset}
        strokeLinecap="butt"
      />
    );
    offset += length;
    return segment;
  });

  return (
    <div className="oc-donut-wrap">
      <svg
        width="140"
        height="140"
        viewBox="0 0 140 140"
        role="img"
        aria-label={`Clinics by plan: ${entries.map(([plan, count]) => `${plan} ${count}`).join(", ")}`}
      >
        <g transform="rotate(-90 70 70)">{segments}</g>
        <text x="70" y="66" textAnchor="middle" fill="#eef1f6" fontSize="22" fontWeight="700">
          {total}
        </text>
        <text x="70" y="86" textAnchor="middle" fill="#9aa3b5" fontSize="11">
          clinics
        </text>
      </svg>
      <div className="oc-legend">
        {entries.map(([plan, count], index) => (
          <div className="oc-legend-row" key={plan}>
            <span
              className="oc-swatch"
              style={{ background: DONUT_COLORS[index % DONUT_COLORS.length] }}
            />
            {plan}
            <strong>{count}</strong>
          </div>
        ))}
      </div>
    </div>
  );
}

function ReportsBarChart({ clinics }: { readonly clinics: readonly ClinicOverviewCard[] }) {
  const bars = clinics.map((clinic) => ({
    clinic,
    value: clinic.reportsGenerated ?? 0,
  }));
  if (bars.length === 0) return <p className="oc-chart-empty">No clinic data yet.</p>;
  const max = Math.max(1, ...bars.map((bar) => bar.value));
  const hotValue = Math.max(...bars.map((bar) => bar.value));

  return (
    <div
      className="oc-bars"
      role="img"
      aria-label={`Reports generated per clinic: ${bars.map((bar) => `${bar.clinic.clinicCode} ${bar.value}`).join(", ")}`}
    >
      {bars.map((bar) => (
        <div className="oc-bar-col" key={bar.clinic.clinicId}>
          <span className="oc-bar-value" aria-hidden="true">
            {bar.value === hotValue ? bar.value : ""}
          </span>
          <div
            className={bar.value === hotValue ? "oc-bar oc-bar--hot" : "oc-bar"}
            style={{ height: `${Math.max(3, (bar.value / max) * 100)}%` }}
          />
          <span className="oc-bar-label" title={bar.clinic.name}>
            {bar.clinic.name.length > 12 ? `${bar.clinic.name.slice(0, 12)}…` : bar.clinic.name}
          </span>
        </div>
      ))}
    </div>
  );
}

function Meter({
  label,
  text,
  percentage,
}: {
  readonly label: string;
  readonly text: string;
  readonly percentage: number | null;
}) {
  return (
    <div className="oc-meter">
      <div className="oc-meter-row">
        <span>{label}</span>
        <span>{text}</span>
      </div>
      {percentage !== null ? (
        <div
          className="oc-meter-track"
          role="img"
          aria-label={`${label}: ${text}, ${percentage}% of limit`}
        >
          <div className="oc-meter-fill" style={{ width: `${percentage}%` }} />
        </div>
      ) : null}
    </div>
  );
}

function ClinicActions({
  clinic,
  onGrantAccess,
  onSuspendAccess,
  onBlockAccess,
  onReactivateAccess,
}: {
  readonly clinic: ClinicOverviewCard;
  readonly onGrantAccess?: ((clinicId: string) => void) | undefined;
  readonly onSuspendAccess?: ((clinicId: string) => void) | undefined;
  readonly onBlockAccess?: ((clinicId: string) => void) | undefined;
  readonly onReactivateAccess?: ((clinicId: string) => void) | undefined;
}) {
  return (
    <div className="oc-actions">
      {clinic.status === "inactive" && onGrantAccess ? (
        <button
          type="button"
          className="oc-btn oc-btn--primary"
          onClick={() => {
            onGrantAccess(clinic.clinicId);
          }}
        >
          Grant access
        </button>
      ) : null}
      {clinic.status === "active" && onSuspendAccess ? (
        <button
          type="button"
          className="oc-btn"
          onClick={() => {
            onSuspendAccess(clinic.clinicId);
          }}
        >
          Suspend access
        </button>
      ) : null}
      {(clinic.status === "active" || clinic.status === "suspended") && onBlockAccess ? (
        <button
          type="button"
          className="oc-btn oc-btn--danger"
          onClick={() => {
            onBlockAccess(clinic.clinicId);
          }}
        >
          Block access
        </button>
      ) : null}
      {(clinic.status === "suspended" || clinic.status === "blocked") && onReactivateAccess ? (
        <button
          type="button"
          className="oc-btn oc-btn--primary"
          onClick={() => {
            onReactivateAccess(clinic.clinicId);
          }}
        >
          Reactivate access
        </button>
      ) : null}
    </div>
  );
}

export function OwnerDashboard({
  clinics,
  onGrantAccess,
  onSuspendAccess,
  onBlockAccess,
  onReactivateAccess,
}: OwnerDashboardProps) {
  const attentionClinics = clinics.filter(needsAttention);
  const activeSubscriptions = clinics.filter((c) => c.subscriptionStatus === "active").length;
  const trials = clinics.filter((c) => c.subscriptionStatus === "trial").length;
  const coverageValues = clinics
    .map((c) => (c.backupCoveragePct === null ? null : Number(c.backupCoveragePct)))
    .filter((v): v is number => v !== null && Number.isFinite(v));
  const averageCoverage =
    coverageValues.length > 0
      ? `${(coverageValues.reduce((sum, v) => sum + v, 0) / coverageValues.length).toFixed(1)}%`
      : "—";

  return (
    <div className="oc">
      <aside className="oc-sidebar" aria-label="Owner console">
        <div className="oc-brand">
          <span className="oc-brand-mark" aria-hidden="true">
            G
          </span>
          GraftVision
        </div>
        <nav className="oc-nav" aria-label="Console sections">
          <span className="oc-nav-label">Console</span>
          <a href="#oc-overview">
            <span className="oc-nav-dot" aria-hidden="true" />
            Overview
          </a>
          <a href="#oc-usage">
            <span className="oc-nav-dot" aria-hidden="true" />
            Usage &amp; plans
          </a>
          <a href="#oc-clinics">
            <span className="oc-nav-dot" aria-hidden="true" />
            Clinics
          </a>
        </nav>
        <div className="oc-sidebar-foot">
          Signed in as the platform owner. Patient data is never shown here.
          <a className="oc-foot-link" href="/platform">
            ← Platform admin
          </a>
        </div>
      </aside>

      <div className="oc-main">
        <header className="oc-topbar" id="oc-overview">
          <div>
            <h1 className="oc-title">Platform overview</h1>
            <p className="oc-subtitle">Here is the summary of overall data.</p>
          </div>
          <span className="oc-owner-chip">
            <span className="oc-nav-dot" aria-hidden="true" />
            Platform Owner
          </span>
        </header>

        {attentionClinics.length > 0 ? (
          <div className="oc-attention" role="status">
            <strong>
              {attentionClinics.length}{" "}
              {attentionClinics.length === 1 ? "clinic needs" : "clinics need"} attention:
            </strong>
            <span>
              {attentionClinics.map((c) => c.name).join(", ")} — review payment standing or access
              state.
            </span>
          </div>
        ) : null}

        <div className="oc-kpis">
          <div className="oc-kpi oc-kpi--hero">
            <div className="oc-kpi-label">Total clinics</div>
            <div className="oc-kpi-value">{clinics.length}</div>
            <div className="oc-kpi-sub">Clinics enrolled on the platform</div>
            <a className="oc-kpi-foot" href="#oc-clinics">
              View clinics →
            </a>
          </div>
          <div className="oc-kpi">
            <div className="oc-kpi-label">Active subscriptions</div>
            <div className="oc-kpi-value">{activeSubscriptions}</div>
            <div className="oc-kpi-sub">Paying clinics in good standing</div>
          </div>
          <div className="oc-kpi">
            <div className="oc-kpi-label">Trials</div>
            <div className="oc-kpi-value">{trials}</div>
            <div className="oc-kpi-sub">Clinics evaluating the platform</div>
          </div>
          <div className="oc-kpi">
            <div className="oc-kpi-label">Avg backup coverage</div>
            <div className="oc-kpi-value">{averageCoverage}</div>
            <div className="oc-kpi-sub">Across clinics with backup data</div>
          </div>
        </div>

        <div className="oc-grid" id="oc-usage">
          <section className="oc-card" aria-labelledby="oc-reports-title">
            <div className="oc-card-head">
              <div>
                <h2 className="oc-card-title" id="oc-reports-title">
                  Reports this period
                </h2>
                <p className="oc-card-sub">Generated consultations per clinic</p>
              </div>
            </div>
            <ReportsBarChart clinics={clinics} />
          </section>
          <section className="oc-card" aria-labelledby="oc-planmix-title">
            <div className="oc-card-head">
              <div>
                <h2 className="oc-card-title" id="oc-planmix-title">
                  Plan mix
                </h2>
                <p className="oc-card-sub">Clinics by subscription plan</p>
              </div>
            </div>
            <PlanMixDonut clinics={clinics} />
          </section>
        </div>

        <section className="oc-card" id="oc-clinics" aria-labelledby="oc-clinics-title">
          <div className="oc-card-head">
            <div>
              <h2 className="oc-card-title" id="oc-clinics-title">
                Clinics
              </h2>
              <p className="oc-card-sub">
                Operational status, usage vs plan limits, backup and payment standing
              </p>
            </div>
          </div>
          {clinics.length === 0 ? (
            <div className="oc-empty">
              <strong>No clinics are enrolled yet.</strong>
              <p>Clinics you provision will appear here with their operational overview.</p>
            </div>
          ) : (
            <div className="oc-table-wrap">
              <table className="oc-table">
                <thead>
                  <tr>
                    <th scope="col">Clinic</th>
                    <th scope="col">Status</th>
                    <th scope="col">Plan</th>
                    <th scope="col">Doctors</th>
                    <th scope="col">Patients</th>
                    <th scope="col">Reports</th>
                    <th scope="col">Storage</th>
                    <th scope="col">Backup</th>
                    <th scope="col">Payment</th>
                    <th scope="col">Actions</th>
                  </tr>
                </thead>
                <tbody>
                  {clinics.map((clinic) => {
                    const dataUsed =
                      clinic.dataVolumeBytes === null ? null : Number(clinic.dataVolumeBytes);
                    const dataLimit =
                      clinic.maxStorageBytes === null ? null : Number(clinic.maxStorageBytes);
                    return (
                      <tr key={clinic.clinicId}>
                        <td>
                          <span className="oc-clinic-name">{clinic.name}</span>{" "}
                          <span className="oc-clinic-code">{clinic.clinicCode}</span>
                        </td>
                        <td>
                          <span className={pillClass(clinic.status)}>{clinic.status}</span>
                        </td>
                        <td>{planLabel(clinic)}</td>
                        <td>
                          <Meter
                            label="Doctors"
                            text={formatLimit(clinic.doctorCount, clinic.maxDoctors, "doctors")}
                            percentage={usagePercentage(clinic.doctorCount, clinic.maxDoctors)}
                          />
                        </td>
                        <td>
                          <Meter
                            label="Patients"
                            text={formatLimit(clinic.patientCount, clinic.maxPatients, "patients")}
                            percentage={usagePercentage(clinic.patientCount, clinic.maxPatients)}
                          />
                        </td>
                        <td>
                          <Meter
                            label="Reports"
                            text={formatLimit(
                              clinic.reportsGenerated,
                              clinic.maxConsultationsPerMonth,
                              "allowed",
                            )}
                            percentage={usagePercentage(
                              clinic.reportsGenerated,
                              clinic.maxConsultationsPerMonth,
                            )}
                          />
                        </td>
                        <td>
                          <Meter
                            label="Storage"
                            text={`${formatBytes(clinic.dataVolumeBytes)} of ${formatBytes(clinic.maxStorageBytes)}`}
                            percentage={usagePercentage(
                              Number.isFinite(dataUsed) ? dataUsed : null,
                              Number.isFinite(dataLimit) ? dataLimit : null,
                            )}
                          />
                        </td>
                        <td>
                          <span>{backupLabel(clinic.backupCoveragePct)}</span>
                          {clinic.lastSuccessfulBackupAt ? (
                            <span className="oc-clinic-code">
                              Last backup {clinic.lastSuccessfulBackupAt}
                            </span>
                          ) : null}
                        </td>
                        <td>{paymentLabel(clinic)}</td>
                        <td>
                          <ClinicActions
                            clinic={clinic}
                            onGrantAccess={onGrantAccess}
                            onSuspendAccess={onSuspendAccess}
                            onBlockAccess={onBlockAccess}
                            onReactivateAccess={onReactivateAccess}
                          />
                        </td>
                      </tr>
                    );
                  })}
                </tbody>
              </table>
            </div>
          )}
        </section>

        <p className="oc-note">
          <strong>Operational metadata only.</strong> This dashboard never shows patient,
          consultation, report, or scan content.
        </p>
      </div>
    </div>
  );
}
