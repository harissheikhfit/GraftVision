"use client";

import { useCallback, useState } from "react";

import type { ModelPackageSummary } from "@graftvision/database";

import { ModelUploadPanel } from "./model-upload-panel";
import { ModelViewer } from "./model-viewer";
import { RegionEditorPanel } from "./region-editor-panel";

import type { RegionOverlay } from "./region-editor";

function humanizeMode(mode: string): string {
  return mode
    .split("_")
    .map((word) => word.charAt(0).toUpperCase() + word.slice(1))
    .join(" ");
}

/**
 * The consultation's 3D model area: upload for direct GLB scans plus the
 * viewer for recorded model packages. The section always renders — the
 * viewer appears once a real package exists.
 */
export function ModelViewerSection({
  consultationId,
  patientId,
  packages,
}: {
  readonly consultationId: string;
  readonly patientId: string;
  readonly packages: readonly ModelPackageSummary[];
}) {
  const [selectedId, setSelectedId] = useState<string | null>(packages[0]?.id ?? null);
  // REGION-002 editor ↔ viewer wiring: taps on the model place points, the
  // editor mirrors its regions back as overlays, and picking is on exactly
  // while a region is open for drawing.
  const [pickedPoint, setPickedPoint] = useState<{ x: number; y: number; z: number } | null>(null);
  const [picking, setPicking] = useState(false);
  const [overlays, setOverlays] = useState<readonly RegionOverlay[]>([]);
  const handlePickedPointConsumed = useCallback(() => {
    setPickedPoint(null);
  }, []);
  const handlePickingChange = useCallback((value: boolean) => {
    setPicking(value);
  }, []);
  const handleOverlaysChange = useCallback((value: readonly RegionOverlay[]) => {
    setOverlays(value);
  }, []);

  const first = packages[0];
  const selected =
    first === undefined ? null : (packages.find((pkg) => pkg.id === selectedId) ?? first);

  return (
    <section aria-label="3D scalp model review" data-testid="model-viewer-section">
      <h2>3D scalp model</h2>
      <ModelUploadPanel consultationId={consultationId} />
      {selected === null ? (
        <p data-testid="model-viewer-empty">
          No 3D model yet. Upload a scan above to review it here.
        </p>
      ) : (
        <>
          {packages.length > 1 && (
            <label>
              Model package
              <select
                aria-label="Model package"
                onChange={(event) => {
                  setSelectedId(event.target.value);
                }}
                value={selected.id}
              >
                {packages.map((pkg) => (
                  <option key={pkg.id} value={pkg.id}>
                    {humanizeMode(pkg.modelMode)} —{" "}
                    {pkg.createdAt instanceof Date
                      ? pkg.createdAt.toLocaleDateString()
                      : String(pkg.createdAt)}
                  </option>
                ))}
              </select>
            </label>
          )}
          <p data-testid="model-viewer-version">
            {humanizeMode(selected.modelMode)} · {selected.engineName} {selected.engineVersion} ·
            revision {selected.geometryRevision}
          </p>
          {/* Direct uploads carry no calibrated scale: model units are relative
              and the viewer must never be read as a measurement authority. */}
          {selected.engineName === "direct-upload-v1" && (
            <p data-testid="model-viewer-calibration">
              Calibration: not calibrated — model units are relative, not millimetres.
            </p>
          )}
          <ModelViewer
            key={`viewer:${selected.id}`}
            modelPackageId={selected.id}
            mode={selected.modelMode}
            onPickPoint={setPickedPoint}
            pickingEnabled={picking}
            regionOverlays={overlays}
            summary={{
              engineName: selected.engineName,
              engineVersion: selected.engineVersion,
              geometryRevision: selected.geometryRevision,
              modeLabel: humanizeMode(selected.modelMode),
            }}
          />
          {/* REGION-002: the manual region editor. Keyed by package so
              switching models reloads only that model's regions. */}
          <RegionEditorPanel
            key={`editor:${selected.id}`}
            consultationId={consultationId}
            geometryRevision={selected.geometryRevision}
            modelPackageId={selected.id}
            onOverlaysChange={handleOverlaysChange}
            onPickedPointConsumed={handlePickedPointConsumed}
            onPickingChange={handlePickingChange}
            patientId={patientId}
            pickedPoint={pickedPoint}
          />
        </>
      )}
    </section>
  );
}
