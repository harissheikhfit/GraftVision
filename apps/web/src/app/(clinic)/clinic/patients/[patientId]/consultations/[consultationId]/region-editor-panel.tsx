"use client";

import { useEffect, useReducer, useRef, useState } from "react";

import {
  KEYBOARD_NUDGE_MAP,
  KEYBOARD_NUDGE_STEP,
  KEYBOARD_NUDGE_STEP_LARGE,
  REGION_CODES,
  REGION_LABELS,
  REGION_PATTERNS,
  canRedo,
  canUndo,
  clampCoordinate,
  createEditorPoint,
  createPointId,
  describeRegion,
  editorReducer,
  emptyEditorState,
  isConflictError,
  isDeniedError,
  openRegion,
  regionsFromServer,
  toRegionOverlay,
  toSavePayload,
  validateClosedRegion,
  validateRegionForSave,
  type EditorRegion,
  type RegionCode,
  type RegionOverlay,
} from "./region-editor";
import {
  archiveRegionAction,
  readScalpRegionsAction,
  restoreRegionAction,
  saveRegionDraftAction,
  submitRegionForReviewAction,
} from "./region-editor-actions";

const ARCHIVE_REASONS = [
  "marked_in_error",
  "duplicate_region",
  "excluded_from_plan",
  "administrative_cleanup",
  "other_controlled",
] as const;
const RESTORE_REASONS = [
  "archived_in_error",
  "reinstated_to_plan",
  "administrative_restore",
] as const;

/**
 * REGION-002 — Manual region editor panel (ADR-006).
 *
 * The doctor marks regions ON THE 3D MODEL: tapping the model places a
 * boundary point (picking is enabled while a region is open), and the
 * keyboard alternative below edits every point numerically — no pointer
 * required. Saves go through the REGION-001 domain (doctor-only,
 * revision-pinned, idempotent, audited). "Submit for review" is the
 * editor's terminal step; approval itself stays in the approval domain.
 * No auto segmentation: every point is placed by the doctor.
 */
export function RegionEditorPanel({
  consultationId,
  patientId,
  modelPackageId,
  geometryRevision,
  pickedPoint,
  onPickedPointConsumed,
  onPickingChange,
  onOverlaysChange,
}: {
  readonly consultationId: string;
  readonly patientId: string;
  readonly modelPackageId: string;
  readonly geometryRevision: number;
  readonly pickedPoint: { x: number; y: number; z: number } | null;
  readonly onPickedPointConsumed: () => void;
  readonly onPickingChange: (picking: boolean) => void;
  readonly onOverlaysChange: (overlays: readonly RegionOverlay[]) => void;
}) {
  const [state, dispatch] = useReducer(editorReducer, undefined, emptyEditorState);
  const [newCode, setNewCode] = useState<RegionCode>("frontal_recipient_region");
  const [notice, setNotice] = useState("");
  const [saving, setSaving] = useState(false);
  const [newPoint, setNewPoint] = useState({ x: "0", y: "0", z: "0" });
  const [rowReasons, setRowReasons] = useState<Record<string, string>>({});
  const stateRef = useRef(state);
  const panelRef = useRef<HTMLElement | null>(null);

  // Keep the ref in sync for the window key handler (which reads state at
  // event time, outside render).
  useEffect(() => {
    stateRef.current = state;
  }, [state]);

  const route = { consultationId, patientId };
  const active = state.regions.find((region) => region.id === state.activeRegionId) ?? null;
  const open = openRegion(state) ?? null;
  const unusedCodes = REGION_CODES.filter(
    (code) => !state.regions.some((region) => region.code === code),
  );

  // Load saved regions once (doctor-only read; null = denied/failed).
  // Only regions bound to THIS model package are editable here: a region
  // saved against another package (or another source) is never re-saved
  // against this one — its source binding is part of its versioned identity.
  useEffect(() => {
    let cancelled = false;
    void readScalpRegionsAction(route, consultationId).then((rows) => {
      if (cancelled) return;
      if (rows === null) {
        setNotice("Saved regions could not be loaded.");
        return;
      }
      dispatch({
        type: "LOAD_REGIONS",
        regions: regionsFromServer(
          rows
            .filter((row) => row.sourceKind === "model" && row.sourceReferenceId === modelPackageId)
            .map((row) => ({
              regionId: row.regionId,
              code: row.regionCode,
              revision: row.revision,
              lifecycleState: row.lifecycleState,
              currentVersionId: row.currentVersionId,
              status: row.regionStatus,
              boundaryPoints: row.boundaryPoints,
            })),
        ),
      });
    });
    return () => {
      cancelled = true;
    };
    // eslint-disable-next-line react-hooks/exhaustive-deps -- load once per consultation + package
  }, [consultationId]);

  // A tap on the 3D model places a point in the open region.
  useEffect(() => {
    if (pickedPoint === null) return;
    const current = stateRef.current;
    const currentOpen = openRegion(current);
    if (currentOpen === undefined || currentOpen.id !== current.activeRegionId) {
      onPickedPointConsumed();
      return;
    }
    const placed = createEditorPoint(
      clampCoordinate(pickedPoint.x),
      clampCoordinate(pickedPoint.y),
      clampCoordinate(pickedPoint.z),
      currentOpen.points.length,
    );
    dispatch({ type: "ADD_POINT", point: placed });
    // The new point becomes the selected point, so arrow keys nudge it.
    dispatch({ type: "SELECT_POINT", pointId: placed.id });
    onPickedPointConsumed();
  }, [pickedPoint, onPickedPointConsumed]);

  // Picking is on exactly while a region is open for drawing.
  useEffect(() => {
    onPickingChange(open !== null);
  }, [open, onPickingChange]);

  // Mirror editor regions into the 3D overlay.
  useEffect(() => {
    onOverlaysChange(state.regions.map(toRegionOverlay));
  }, [state.regions, onOverlaysChange]);

  function handleCloseRegion(): void {
    if (open === null) return;
    const validation = validateClosedRegion(open.points);
    if (!validation.valid) {
      setNotice(validation.errors.join(" "));
      return;
    }
    dispatch({ type: "CLOSE_REGION" });
    setNotice(`${REGION_LABELS[open.code]} closed. Save the draft or submit it for review.`);
  }

  function handleAddManualPoint(): void {
    if (open === null) return;
    const x = Number(newPoint.x);
    const y = Number(newPoint.y);
    const z = Number(newPoint.z);
    if (![x, y, z].every(Number.isFinite)) {
      setNotice("Enter a number for x, y, and z.");
      return;
    }
    const placed = createEditorPoint(x, y, z, open.points.length);
    dispatch({ type: "ADD_POINT", point: placed });
    // The new point becomes the selected point, so arrow keys nudge it.
    dispatch({ type: "SELECT_POINT", pointId: placed.id });
  }

  async function handleSave(status: "draft" | "review"): Promise<void> {
    if (active === null) return;
    let payload;
    try {
      payload = toSavePayload(active, { modelPackageId, geometryRevision, regionStatus: status });
    } catch (error) {
      setNotice(error instanceof Error ? error.message : "Region is not saveable.");
      return;
    }
    setSaving(true);
    const formData = new FormData();
    if (payload.regionId !== null) formData.set("regionId", payload.regionId);
    formData.set("regionCode", payload.regionCode);
    formData.set("points", JSON.stringify(payload.boundaryPoints));
    formData.set("modelPackageId", payload.sourceReferenceId);
    formData.set("geometryRevision", String(payload.sourceRevision));
    formData.set("expectedRevision", String(payload.expectedRevision));
    formData.set("idempotencyKey", createPointId());
    const action = status === "review" ? submitRegionForReviewAction : saveRegionDraftAction;
    const result = await action(route, {}, formData);
    setSaving(false);
    if (
      result.status === "success" &&
      result.versionId !== undefined &&
      result.revision !== undefined
    ) {
      dispatch({
        type: "APPLY_SAVED",
        regionId: active.id,
        versionId: result.versionId,
        revision: result.revision,
        status,
      });
      setNotice(result.message ?? "Saved.");
      return;
    }
    if (result.status === "conflict" || (result.message && isConflictError(result.message))) {
      setNotice("This region was updated by someone else. Refresh the page and try again.");
      return;
    }
    if (result.status === "denied" || (result.message && isDeniedError(result.message))) {
      setNotice("This action is not available.");
      return;
    }
    setNotice(result.message ?? "Unable to update the region.");
  }

  async function handleArchive(region: EditorRegion): Promise<void> {
    const reason = rowReasons[region.id] ?? ARCHIVE_REASONS[0];
    const formData = new FormData();
    formData.set("regionId", region.id);
    formData.set("expectedRevision", String(region.expectedRevision));
    formData.set("reasonCode", reason ?? "");
    formData.set("idempotencyKey", createPointId());
    const result = await archiveRegionAction(route, {}, formData);
    if (result.status === "success") {
      dispatch({ type: "MARK_ARCHIVED", regionId: region.id });
      setNotice(`${REGION_LABELS[region.code]} archived.`);
    } else {
      setNotice(result.message ?? "Unable to archive the region.");
    }
  }

  async function handleRestore(region: EditorRegion): Promise<void> {
    const reason = rowReasons[region.id] ?? RESTORE_REASONS[0];
    const formData = new FormData();
    formData.set("regionId", region.id);
    formData.set("expectedRevision", String(region.expectedRevision));
    formData.set("reasonCode", reason ?? "");
    formData.set("idempotencyKey", createPointId());
    const result = await restoreRegionAction(route, {}, formData);
    if (result.status === "success") {
      dispatch({ type: "MARK_RESTORED", regionId: region.id });
      setNotice(`${REGION_LABELS[region.code]} restored.`);
    } else {
      setNotice(result.message ?? "Unable to restore the region.");
    }
  }

  // Keyboard alternative (window-level, like the presentation screen):
  // Ctrl/Cmd+Z undo, Ctrl/Cmd+Shift+Z / Ctrl/Cmd+Y redo, and arrow keys /
  // Page Up / Page Down nudge the SELECTED point (Shift = large step).
  // Inputs keep their native arrow-key behaviour.
  useEffect(() => {
    function onKeyDown(event: KeyboardEvent): void {
      const target = event.target as HTMLElement | null;
      const tag = target?.tagName;
      if (tag === "INPUT" || tag === "SELECT" || tag === "TEXTAREA") return;
      if ((event.metaKey || event.ctrlKey) && event.key.toLowerCase() === "z") {
        event.preventDefault();
        dispatch({ type: event.shiftKey ? "REDO" : "UNDO" });
        return;
      }
      if ((event.metaKey || event.ctrlKey) && event.key.toLowerCase() === "y") {
        event.preventDefault();
        dispatch({ type: "REDO" });
        return;
      }
      const nudge = KEYBOARD_NUDGE_MAP[event.key];
      const current = stateRef.current;
      const currentActive =
        current.regions.find((region) => region.id === current.activeRegionId) ?? null;
      if (
        nudge === undefined ||
        current.selectedPointId === null ||
        currentActive === null ||
        currentActive.lifecycleState !== "active"
      ) {
        return;
      }
      // Only hijack arrows while focus sits inside this panel.
      const panel = panelRef.current;
      if (panel === null || target === null || !panel.contains(target)) return;
      event.preventDefault();
      const step = event.shiftKey ? KEYBOARD_NUDGE_STEP_LARGE : KEYBOARD_NUDGE_STEP;
      dispatch({
        type: "NUDGE_POINT",
        regionId: currentActive.id,
        pointId: current.selectedPointId,
        axis: nudge.axis,
        delta: nudge.direction * step,
      });
    }
    window.addEventListener("keydown", onKeyDown);
    return () => {
      window.removeEventListener("keydown", onKeyDown);
    };
  }, []);

  const saveValidation = active === null ? null : validateRegionForSave(active);

  return (
    <section aria-label="Region editor" data-testid="region-editor-panel" ref={panelRef}>
      <h3>Region editor</h3>
      <p>
        Manual marking only — every boundary point is placed by the doctor. No automatic
        segmentation. Regions are drawn on the 3D model; model units are relative, not millimetres.
      </p>
      <p aria-live="polite" role="status">
        {notice}
      </p>

      <div>
        <label>
          New region
          <select
            aria-label="New region type"
            disabled={open !== null || unusedCodes.length === 0}
            onChange={(event) => {
              setNewCode(event.target.value as RegionCode);
            }}
            value={unusedCodes.includes(newCode) ? newCode : (unusedCodes[0] ?? newCode)}
          >
            {unusedCodes.map((code) => (
              <option key={code} value={code}>
                {REGION_LABELS[code]} — {REGION_PATTERNS[code].description}
              </option>
            ))}
          </select>
        </label>
        <button
          disabled={open !== null || unusedCodes.length === 0}
          onClick={() => {
            dispatch({ type: "START_REGION", code: newCode, id: createPointId() });
            setNotice(
              `${REGION_LABELS[newCode]} started. Tap the model to place points, or type coordinates below.`,
            );
          }}
          type="button"
        >
          Start region
        </button>
        {open !== null && (
          <p>Drawing {REGION_LABELS[open.code]} — tap the model to place a point. Drag to orbit.</p>
        )}
      </div>

      {state.regions.length > 0 && (
        <ul>
          {state.regions.map((region) => (
            <li key={region.id}>
              <span>
                {REGION_LABELS[region.code]} — {REGION_PATTERNS[region.code].description} ·{" "}
                {region.points.length} points · {region.closed ? "closed" : "open"} ·{" "}
                {region.status}
                {region.lifecycleState !== "active" ? ` · ${region.lifecycleState}` : ""}
                {region.dirty ? " · unsaved changes" : ""}
              </span>{" "}
              <span aria-hidden="true">{`[${REGION_PATTERNS[region.code].pattern}]`}</span>
              <button
                onClick={() => {
                  dispatch({ type: "SELECT_REGION", regionId: region.id });
                }}
                type="button"
              >
                {state.activeRegionId === region.id ? "Selected" : "Edit"}
              </button>
              <button
                onClick={() => {
                  dispatch({ type: "TOGGLE_HIDDEN", regionId: region.id });
                }}
                type="button"
              >
                {region.hidden ? "Show" : "Hide"}
              </button>
              {region.savedVersionId === null ? (
                <button
                  onClick={() => {
                    dispatch({ type: "DISCARD_REGION", regionId: region.id });
                  }}
                  type="button"
                >
                  Discard
                </button>
              ) : region.lifecycleState === "active" ? (
                <>
                  <label>
                    Archive reason
                    <select
                      aria-label={`Archive reason for ${REGION_LABELS[region.code]}`}
                      onChange={(event) => {
                        setRowReasons((current) => ({
                          ...current,
                          [region.id]: event.target.value,
                        }));
                      }}
                      value={rowReasons[region.id] ?? ARCHIVE_REASONS[0]}
                    >
                      {ARCHIVE_REASONS.map((reason) => (
                        <option key={reason} value={reason}>
                          {reason.replaceAll("_", " ")}
                        </option>
                      ))}
                    </select>
                  </label>
                  <button
                    onClick={() => {
                      void handleArchive(region);
                    }}
                    type="button"
                  >
                    Delete (archive)
                  </button>
                </>
              ) : (
                <>
                  <label>
                    Restore reason
                    <select
                      aria-label={`Restore reason for ${REGION_LABELS[region.code]}`}
                      onChange={(event) => {
                        setRowReasons((current) => ({
                          ...current,
                          [region.id]: event.target.value,
                        }));
                      }}
                      value={rowReasons[region.id] ?? RESTORE_REASONS[0]}
                    >
                      {RESTORE_REASONS.map((reason) => (
                        <option key={reason} value={reason}>
                          {reason.replaceAll("_", " ")}
                        </option>
                      ))}
                    </select>
                  </label>
                  <button
                    onClick={() => {
                      void handleRestore(region);
                    }}
                    type="button"
                  >
                    Restore
                  </button>
                </>
              )}
            </li>
          ))}
        </ul>
      )}

      {active !== null && (
        <div>
          <h4>
            Editing {REGION_LABELS[active.code]} — {REGION_PATTERNS[active.code].description}
          </h4>
          <p aria-live="polite">{describeRegion(active)}</p>
          {active.lifecycleState !== "active" && (
            <p>Archived regions cannot be edited. Restore it to edit again.</p>
          )}

          {active.points.length > 0 && (
            <table>
              <caption>
                Boundary points — edit any coordinate numerically, or select a point and use arrow
                keys (x/y), Page Up / Page Down (z); hold Shift for a larger step.
              </caption>
              <thead>
                <tr>
                  <th scope="col">#</th>
                  <th scope="col">x</th>
                  <th scope="col">y</th>
                  <th scope="col">z</th>
                  <th scope="col">Nudge</th>
                  <th scope="col">Actions</th>
                </tr>
              </thead>
              <tbody>
                {active.points.map((point) => (
                  <tr key={point.id}>
                    <td>{point.order_index + 1}</td>
                    {(["x", "y", "z"] as const).map((axis) => (
                      <td key={axis}>
                        <label>
                          <span>{axis}</span>
                          <input
                            aria-label={`Point ${point.order_index + 1} ${axis}`}
                            disabled={active.lifecycleState !== "active"}
                            max="2"
                            min="-2"
                            onChange={(event) => {
                              const value = Number(event.target.value);
                              if (!Number.isFinite(value)) return;
                              dispatch({
                                type: "MOVE_POINT",
                                regionId: active.id,
                                pointId: point.id,
                                x: axis === "x" ? value : point.x,
                                y: axis === "y" ? value : point.y,
                                z: axis === "z" ? value : point.z,
                              });
                            }}
                            step="0.05"
                            type="number"
                            value={point[axis]}
                          />
                        </label>
                      </td>
                    ))}
                    <td>
                      <button
                        aria-label={`Nudge point ${point.order_index + 1} left`}
                        disabled={active.lifecycleState !== "active"}
                        onClick={() => {
                          dispatch({
                            type: "NUDGE_POINT",
                            regionId: active.id,
                            pointId: point.id,
                            axis: "x",
                            delta: -KEYBOARD_NUDGE_STEP,
                          });
                        }}
                        type="button"
                      >
                        ←
                      </button>
                      <button
                        aria-label={`Nudge point ${point.order_index + 1} right`}
                        disabled={active.lifecycleState !== "active"}
                        onClick={() => {
                          dispatch({
                            type: "NUDGE_POINT",
                            regionId: active.id,
                            pointId: point.id,
                            axis: "x",
                            delta: KEYBOARD_NUDGE_STEP,
                          });
                        }}
                        type="button"
                      >
                        →
                      </button>
                      <button
                        aria-label={`Nudge point ${point.order_index + 1} down`}
                        disabled={active.lifecycleState !== "active"}
                        onClick={() => {
                          dispatch({
                            type: "NUDGE_POINT",
                            regionId: active.id,
                            pointId: point.id,
                            axis: "y",
                            delta: -KEYBOARD_NUDGE_STEP,
                          });
                        }}
                        type="button"
                      >
                        ↓
                      </button>
                      <button
                        aria-label={`Nudge point ${point.order_index + 1} up`}
                        disabled={active.lifecycleState !== "active"}
                        onClick={() => {
                          dispatch({
                            type: "NUDGE_POINT",
                            regionId: active.id,
                            pointId: point.id,
                            axis: "y",
                            delta: KEYBOARD_NUDGE_STEP,
                          });
                        }}
                        type="button"
                      >
                        ↑
                      </button>
                    </td>
                    <td>
                      <button
                        disabled={active.lifecycleState !== "active"}
                        onClick={() => {
                          dispatch({ type: "SELECT_POINT", pointId: point.id });
                        }}
                        type="button"
                      >
                        Select
                      </button>
                      <button
                        disabled={active.lifecycleState !== "active"}
                        onClick={() => {
                          dispatch({
                            type: "DELETE_POINT",
                            regionId: active.id,
                            pointId: point.id,
                          });
                        }}
                        type="button"
                      >
                        Delete point
                      </button>
                    </td>
                  </tr>
                ))}
              </tbody>
            </table>
          )}

          {open !== null && open.id === active.id && (
            <fieldset>
              <legend>Add a point by coordinates (keyboard alternative)</legend>
              {(["x", "y", "z"] as const).map((axis) => (
                <label key={axis}>
                  {axis}
                  <input
                    aria-label={`New point ${axis}`}
                    max="2"
                    min="-2"
                    onChange={(event) => {
                      setNewPoint((current) => ({ ...current, [axis]: event.target.value }));
                    }}
                    step="0.05"
                    type="number"
                    value={newPoint[axis]}
                  />
                </label>
              ))}
              <button onClick={handleAddManualPoint} type="button">
                Add point
              </button>
              <p>
                {active.points.length} of at least 4 points placed.{" "}
                {active.points.length >= 4
                  ? "Ready to close."
                  : `Add ${4 - active.points.length} more to close.`}
              </p>
            </fieldset>
          )}

          <div>
            {open !== null && open.id === active.id && (
              <button onClick={handleCloseRegion} type="button">
                Close region
              </button>
            )}
            <button
              disabled={!canUndo(state)}
              onClick={() => {
                dispatch({ type: "UNDO" });
              }}
              type="button"
            >
              Undo
            </button>
            <button
              disabled={!canRedo(state)}
              onClick={() => {
                dispatch({ type: "REDO" });
              }}
              type="button"
            >
              Redo
            </button>
            <button
              disabled={
                saving ||
                active.lifecycleState !== "active" ||
                saveValidation === null ||
                !saveValidation.valid
              }
              onClick={() => {
                void handleSave("draft");
              }}
              type="button"
            >
              {saving ? "Saving…" : "Save draft"}
            </button>
            <button
              disabled={
                saving ||
                active.lifecycleState !== "active" ||
                saveValidation === null ||
                !saveValidation.valid
              }
              onClick={() => {
                void handleSave("review");
              }}
              type="button"
            >
              {saving ? "Saving…" : "Submit for review"}
            </button>
            {saveValidation !== null && !saveValidation.valid && (
              <ul>
                {saveValidation.errors.map((error) => (
                  <li key={error}>{error}</li>
                ))}
              </ul>
            )}
          </div>
        </div>
      )}
    </section>
  );
}
