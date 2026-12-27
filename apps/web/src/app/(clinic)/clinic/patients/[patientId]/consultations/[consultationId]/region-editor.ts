/**
 * REGION-002 — Manual region editor logic (ADR-006).
 *
 * Pure, framework-free editor state machine for manual region marking ON THE
 * 3D MODEL. The editor works against the REGION-001 `scalp_region` domain:
 * saves go through `save_scalp_region` (doctor-only, revision-pinned,
 * idempotent, audited) with source_kind 'model' bound to the model package
 * id + geometry revision. Approval stays outside the editor: the editor
 * saves draft versions and submits them for review (`region_status`
 * 'review'); approval itself remains in the approval domain.
 *
 * No auto segmentation, no AI involvement: every boundary point is placed
 * by the doctor — by tapping the 3D model, by typing coordinates, or by
 * nudging a selected point with the keyboard.
 *
 * Undo/redo covers drawing and editing (points, close, hide, discard).
 * Server actions (save, submit, archive, restore) are append-only version
 * transitions and are deliberately NOT undoable — their reverse is a new
 * version (save again) or the explicit restore action.
 */

export type RegionCode =
  | "frontal_recipient_region"
  | "mid_scalp_region"
  | "crown_region"
  | "left_temporal_region"
  | "right_temporal_region"
  | "donor_rear_region"
  | "donor_left_region"
  | "donor_right_region"
  | "exclusion_region";

export const REGION_CODES: readonly RegionCode[] = [
  "frontal_recipient_region",
  "mid_scalp_region",
  "crown_region",
  "left_temporal_region",
  "right_temporal_region",
  "donor_rear_region",
  "donor_left_region",
  "donor_right_region",
  "exclusion_region",
] as const;

/** Human label per region code (TASKS.md REGION-002: labels). */
export const REGION_LABELS: Record<RegionCode, string> = {
  frontal_recipient_region: "Frontal recipient",
  mid_scalp_region: "Mid-scalp",
  crown_region: "Crown",
  left_temporal_region: "Left temporal",
  right_temporal_region: "Right temporal",
  donor_rear_region: "Donor rear",
  donor_left_region: "Donor left",
  donor_right_region: "Donor right",
  exclusion_region: "Exclusion",
};

/**
 * Fill pattern per region code (TASKS.md REGION-002: patterns). Patterns are
 * the non-colour cue: regions must stay distinguishable without colour, for
 * colour-vision deficiency, monochrome print, and screen-reader description.
 * The 3D overlay draws the pattern label alongside the colour.
 */
export const REGION_PATTERNS: Record<RegionCode, { pattern: string; description: string }> = {
  frontal_recipient_region: { pattern: "solid", description: "Solid fill" },
  mid_scalp_region: { pattern: "diagonal-hatch", description: "Diagonal hatch" },
  crown_region: { pattern: "dots", description: "Dotted fill" },
  left_temporal_region: { pattern: "crosshatch", description: "Crosshatch" },
  right_temporal_region: { pattern: "vertical-hatch", description: "Vertical hatch" },
  donor_rear_region: { pattern: "horizontal-hatch", description: "Horizontal hatch" },
  donor_left_region: { pattern: "grid", description: "Grid" },
  donor_right_region: { pattern: "diagonal-crosshatch", description: "Diagonal crosshatch" },
  exclusion_region: { pattern: "x-hatch", description: "X hatch — excluded from planning" },
};

/** Overlay colour per region code. Colour is never the only cue (see REGION_PATTERNS). */
export const REGION_COLORS: Record<RegionCode, string> = {
  frontal_recipient_region: "#2563eb",
  mid_scalp_region: "#0891b2",
  crown_region: "#7c3aed",
  left_temporal_region: "#db2777",
  right_temporal_region: "#ea580c",
  donor_rear_region: "#16a34a",
  donor_left_region: "#65a30d",
  donor_right_region: "#ca8a04",
  exclusion_region: "#dc2626",
};

export const MODEL_COORDINATE_MIN = -2;
export const MODEL_COORDINATE_MAX = 2;
export const MIN_BOUNDARY_POINTS = 4;
export const MAX_BOUNDARY_POINTS = 128;

/** Keyboard-nudge step in normalised model units (arrow keys; Shift = large). */
export const KEYBOARD_NUDGE_STEP = 0.05;
export const KEYBOARD_NUDGE_STEP_LARGE = 0.25;

/** Arrow-key → nudge axis mapping for the keyboard alternative. */
export const KEYBOARD_NUDGE_MAP: Record<
  string,
  { readonly axis: "x" | "y" | "z"; readonly direction: -1 | 1 }
> = {
  ArrowLeft: { axis: "x", direction: -1 },
  ArrowRight: { axis: "x", direction: 1 },
  ArrowDown: { axis: "y", direction: -1 },
  ArrowUp: { axis: "y", direction: 1 },
  PageDown: { axis: "z", direction: -1 },
  PageUp: { axis: "z", direction: 1 },
};

export interface EditorPoint {
  id: string;
  order_index: number;
  x: number;
  y: number;
  z: number;
}

export type EditorRegionStatus =
  "new" | "draft" | "review" | "approved" | "rejected" | "superseded";
export type EditorLifecycleState = "active" | "superseded" | "archived";

export interface EditorRegion {
  /** Client-side id; equals the server region id once saved. */
  id: string;
  code: RegionCode;
  points: EditorPoint[];
  closed: boolean;
  hidden: boolean;
  status: EditorRegionStatus;
  lifecycleState: EditorLifecycleState;
  /** Server version id of the last saved version, if any. */
  savedVersionId: string | null;
  /** Expected revision for the next save (REGION-001 optimistic concurrency). */
  expectedRevision: number;
  /** True when the editor copy differs from the last saved version. */
  dirty: boolean;
}

export interface EditorSnapshot {
  regions: EditorRegion[];
  activeRegionId: string | null;
  selectedPointId: string | null;
}

export interface EditorState extends EditorSnapshot {
  past: EditorSnapshot[];
  future: EditorSnapshot[];
}

export type EditorAction =
  | { type: "START_REGION"; code: RegionCode; id: string }
  | { type: "ADD_POINT"; point: EditorPoint }
  | { type: "CLOSE_REGION" }
  | { type: "MOVE_POINT"; regionId: string; pointId: string; x: number; y: number; z: number }
  | { type: "NUDGE_POINT"; regionId: string; pointId: string; axis: "x" | "y" | "z"; delta: number }
  | { type: "INSERT_POINT"; regionId: string; afterOrderIndex: number; point: EditorPoint }
  | { type: "DELETE_POINT"; regionId: string; pointId: string }
  | { type: "DISCARD_REGION"; regionId: string }
  | { type: "TOGGLE_HIDDEN"; regionId: string }
  | { type: "SELECT_REGION"; regionId: string | null }
  | { type: "SELECT_POINT"; pointId: string | null }
  | { type: "UNDO" }
  | { type: "REDO" }
  | { type: "LOAD_REGIONS"; regions: EditorRegion[] }
  | {
      type: "APPLY_SAVED";
      regionId: string;
      versionId: string;
      revision: number;
      status: EditorRegionStatus;
    }
  | { type: "MARK_ARCHIVED"; regionId: string }
  | { type: "MARK_RESTORED"; regionId: string };

export function createPointId(): string {
  const cryptoObject = globalThis.crypto;
  if (cryptoObject && typeof cryptoObject.randomUUID === "function") {
    return cryptoObject.randomUUID();
  }
  return `point-${Date.now().toString(36)}-${Math.floor(Math.random() * 1e9).toString(36)}`;
}

export function createEditorPoint(
  x: number,
  y: number,
  z: number,
  orderIndex: number,
): EditorPoint {
  return { id: createPointId(), order_index: orderIndex, x, y, z };
}

export function emptyEditorState(): EditorState {
  return { regions: [], activeRegionId: null, selectedPointId: null, past: [], future: [] };
}

export function canUndo(state: EditorState): boolean {
  return state.past.length > 0;
}

export function canRedo(state: EditorState): boolean {
  return state.future.length > 0;
}

function snapshotOf(state: EditorState): EditorSnapshot {
  return {
    regions: state.regions,
    activeRegionId: state.activeRegionId,
    selectedPointId: state.selectedPointId,
  };
}

/** Push the current snapshot onto the undo stack and clear the redo stack. */
function withHistory(state: EditorState, next: EditorSnapshot): EditorState {
  return { ...next, past: [...state.past, snapshotOf(state)], future: [] };
}

function reindex(points: EditorPoint[]): EditorPoint[] {
  return points.map((point, index) => ({ ...point, order_index: index }));
}

function updateRegion(
  state: EditorState,
  regionId: string,
  update: (region: EditorRegion) => EditorRegion,
  markDirty = true,
): EditorSnapshot {
  return {
    ...snapshotOf(state),
    regions: state.regions.map((region) =>
      region.id === regionId
        ? { ...update(region), dirty: markDirty ? true : region.dirty }
        : region,
    ),
  };
}

/**
 * The one-open-region rule: only one region may be open (unclosed) at a time,
 * so a tap on the model always lands in exactly one region.
 */
export function openRegion(state: EditorState): EditorRegion | undefined {
  return state.regions.find((region) => !region.closed && region.lifecycleState === "active");
}

export function editorReducer(state: EditorState, action: EditorAction): EditorState {
  switch (action.type) {
    case "START_REGION": {
      if (openRegion(state) !== undefined) return state;
      // REGION-001 enforces one region per code per consultation
      // (unique clinic + consultation + region_code): an existing region —
      // saved, archived, or still being drawn — is edited in place, never
      // duplicated. Archived regions come back via Restore, not a new row.
      if (state.regions.some((region) => region.code === action.code)) return state;
      const region: EditorRegion = {
        id: action.id,
        code: action.code,
        points: [],
        closed: false,
        hidden: false,
        status: "new",
        lifecycleState: "active",
        savedVersionId: null,
        expectedRevision: 0,
        dirty: true,
      };
      return withHistory(state, {
        ...snapshotOf(state),
        regions: [...state.regions, region],
        activeRegionId: region.id,
        selectedPointId: null,
      });
    }
    case "ADD_POINT": {
      const open = openRegion(state);
      if (open === undefined || open.id !== state.activeRegionId) return state;
      if (open.points.length >= MAX_BOUNDARY_POINTS) return state;
      return withHistory(
        state,
        updateRegion(state, open.id, (region) => ({
          ...region,
          points: reindex([
            ...region.points,
            { ...action.point, order_index: region.points.length },
          ]),
        })),
      );
    }
    case "CLOSE_REGION": {
      const open = openRegion(state);
      if (open === undefined || open.id !== state.activeRegionId) return state;
      const validation = validateClosedRegion(open.points);
      if (!validation.valid) return state;
      return withHistory(
        state,
        updateRegion(state, open.id, (region) => ({ ...region, closed: true })),
      );
    }
    case "MOVE_POINT": {
      if (!isInModelRange(action.x) || !isInModelRange(action.y) || !isInModelRange(action.z)) {
        return state;
      }
      return withHistory(
        state,
        updateRegion(state, action.regionId, (region) => ({
          ...region,
          points: region.points.map((point) =>
            point.id === action.pointId
              ? { ...point, x: action.x, y: action.y, z: action.z }
              : point,
          ),
        })),
      );
    }
    case "NUDGE_POINT": {
      return withHistory(
        state,
        updateRegion(state, action.regionId, (region) => ({
          ...region,
          points: region.points.map((point) =>
            point.id === action.pointId ? nudgePoint(point, action.axis, action.delta) : point,
          ),
        })),
      );
    }
    case "INSERT_POINT": {
      return withHistory(
        state,
        updateRegion(state, action.regionId, (region) => {
          const points = [...region.points];
          points.splice(action.afterOrderIndex + 1, 0, action.point);
          return { ...region, points: reindex(points) };
        }),
      );
    }
    case "DELETE_POINT": {
      return withHistory(
        state,
        updateRegion(state, action.regionId, (region) => {
          const points = reindex(region.points.filter((point) => point.id !== action.pointId));
          return {
            ...region,
            points,
            closed: region.closed && points.length >= MIN_BOUNDARY_POINTS,
          };
        }),
      );
    }
    case "DISCARD_REGION": {
      const target = state.regions.find((region) => region.id === action.regionId);
      if (target === undefined || target.savedVersionId !== null) return state;
      return withHistory(state, {
        ...snapshotOf(state),
        regions: state.regions.filter((region) => region.id !== action.regionId),
        activeRegionId: state.activeRegionId === action.regionId ? null : state.activeRegionId,
        selectedPointId: null,
      });
    }
    case "TOGGLE_HIDDEN": {
      // Visibility is editor-local display state, not saved geometry: it
      // must not mark the region dirty.
      return withHistory(
        state,
        updateRegion(
          state,
          action.regionId,
          (region) => ({ ...region, hidden: !region.hidden }),
          false,
        ),
      );
    }
    case "SELECT_REGION": {
      return { ...state, activeRegionId: action.regionId, selectedPointId: null };
    }
    case "SELECT_POINT": {
      return { ...state, selectedPointId: action.pointId };
    }
    case "UNDO": {
      if (state.past.length === 0) return state;
      const previous = state.past[state.past.length - 1];
      if (previous === undefined) return state;
      return {
        ...previous,
        past: state.past.slice(0, -1),
        future: [snapshotOf(state), ...state.future],
      };
    }
    case "REDO": {
      if (state.future.length === 0) return state;
      const next = state.future[0];
      if (next === undefined) return state;
      return {
        ...next,
        past: [...state.past, snapshotOf(state)],
        future: state.future.slice(1),
      };
    }
    case "LOAD_REGIONS": {
      return {
        regions: action.regions,
        activeRegionId: null,
        selectedPointId: null,
        past: [],
        future: [],
      };
    }
    case "APPLY_SAVED": {
      return {
        ...state,
        regions: state.regions.map((region) =>
          region.id === action.regionId
            ? {
                ...region,
                savedVersionId: action.versionId,
                expectedRevision: action.revision,
                status: action.status,
                dirty: false,
              }
            : region,
        ),
      };
    }
    case "MARK_ARCHIVED": {
      return {
        ...state,
        regions: state.regions.map((region) =>
          region.id === action.regionId
            ? { ...region, lifecycleState: "archived" as const, dirty: false }
            : region,
        ),
      };
    }
    case "MARK_RESTORED": {
      return {
        ...state,
        regions: state.regions.map((region) =>
          region.id === action.regionId ? { ...region, lifecycleState: "active" as const } : region,
        ),
      };
    }
  }
}

export function isInModelRange(value: number): boolean {
  return Number.isFinite(value) && value >= MODEL_COORDINATE_MIN && value <= MODEL_COORDINATE_MAX;
}

/** Round to 4 decimals: stored boundary points stay short, stable, comparable. */
export function roundCoordinate(value: number): number {
  return Math.round(value * 10000) / 10000;
}

export function clampCoordinate(value: number): number {
  if (!Number.isFinite(value)) return 0;
  return Math.min(MODEL_COORDINATE_MAX, Math.max(MODEL_COORDINATE_MIN, roundCoordinate(value)));
}

/**
 * Keyboard alternative: move one point by a step along one axis, clamped to
 * the model coordinate range. Shift multiplies the step (large nudge).
 */
export function nudgePoint(point: EditorPoint, axis: "x" | "y" | "z", delta: number): EditorPoint {
  return { ...point, [axis]: clampCoordinate(point[axis] + delta) };
}

function shoelaceArea(
  points: EditorPoint[],
  first: "x" | "y" | "z",
  second: "x" | "y" | "z",
): number {
  let sum = 0;
  for (let i = 0; i < points.length; i += 1) {
    const current = points[i];
    const next = points[(i + 1) % points.length];
    if (current === undefined || next === undefined) continue;
    sum += current[first] * next[second] - next[first] * current[second];
  }
  return Math.abs(sum) / 2;
}

/** Projected areas on the three coordinate planes; a real loop has extent in at least one. */
export function polygonProjectedAreas(points: EditorPoint[]): {
  xy: number;
  xz: number;
  yz: number;
} {
  return {
    xy: shoelaceArea(points, "x", "y"),
    xz: shoelaceArea(points, "x", "z"),
    yz: shoelaceArea(points, "y", "z"),
  };
}

function orientation(
  a: { x: number; y: number },
  b: { x: number; y: number },
  c: { x: number; y: number },
): number {
  const value = (b.y - a.y) * (c.x - b.x) - (b.x - a.x) * (c.y - b.y);
  if (Math.abs(value) < 1e-12) return 0;
  return value > 0 ? 1 : 2;
}

function onSegment(
  a: { x: number; y: number },
  b: { x: number; y: number },
  c: { x: number; y: number },
): boolean {
  return (
    b.x <= Math.max(a.x, c.x) + 1e-12 &&
    b.x >= Math.min(a.x, c.x) - 1e-12 &&
    b.y <= Math.max(a.y, c.y) + 1e-12 &&
    b.y >= Math.min(a.y, c.y) - 1e-12
  );
}

/** Segment intersection in one 2D projection, treating touching as intersecting. */
export function segmentsIntersect2D(
  p1: { x: number; y: number },
  p2: { x: number; y: number },
  p3: { x: number; y: number },
  p4: { x: number; y: number },
): boolean {
  const o1 = orientation(p1, p2, p3);
  const o2 = orientation(p1, p2, p4);
  const o3 = orientation(p3, p4, p1);
  const o4 = orientation(p3, p4, p2);
  if (o1 !== o2 && o3 !== o4) return true;
  if (o1 === 0 && onSegment(p1, p3, p2)) return true;
  if (o2 === 0 && onSegment(p1, p4, p2)) return true;
  if (o3 === 0 && onSegment(p3, p1, p4)) return true;
  if (o4 === 0 && onSegment(p3, p2, p4)) return true;
  return false;
}

function project(points: EditorPoint[], first: "x" | "y" | "z", second: "x" | "y" | "z") {
  return points.map((point) => ({ x: point[first], y: point[second] }));
}

/**
 * Self-intersection check in the dominant projection plane (largest projected
 * area). A scalp-surface loop is checked where it is most spread out; skew
 * 3D edges that merely pass near each other off-surface are not false
 * positives. Adjacent edges share a vertex and are excluded, as is the
 * first/last pair of a closed loop.
 */
export function hasSelfIntersection(points: EditorPoint[]): boolean {
  if (points.length < 4) return false;
  const areas = polygonProjectedAreas(points);
  const plane =
    areas.xy >= areas.xz && areas.xy >= areas.yz
      ? (["x", "y"] as const)
      : areas.xz >= areas.yz
        ? (["x", "z"] as const)
        : (["y", "z"] as const);
  const projected = project(points, plane[0], plane[1]);
  const edgeCount = points.length;
  for (let i = 0; i < edgeCount; i += 1) {
    const a1 = projected[i];
    const a2 = projected[(i + 1) % edgeCount];
    if (a1 === undefined || a2 === undefined) continue;
    for (let j = i + 1; j < edgeCount; j += 1) {
      // Adjacent edges and the closing pair share a vertex: not crossings.
      if (j === i + 1) continue;
      if (i === 0 && j === edgeCount - 1) continue;
      const b1 = projected[j];
      const b2 = projected[(j + 1) % edgeCount];
      if (b1 === undefined || b2 === undefined) continue;
      if (segmentsIntersect2D(a1, a2, b1, b2)) return true;
    }
  }
  return false;
}

export interface GeometryValidation {
  valid: boolean;
  errors: string[];
}

/**
 * Full geometry contract for a boundary: the REGION-001 database contract
 * (count, unique ids, 0..n-1 ordering, [-2, 2] range) plus the editor
 * contract (closed, non-degenerate, no self-intersection). The database
 * re-checks its own contract on save; the editor checks everything up front
 * so the doctor gets the reason before a round trip.
 */
export function validateBoundaryPoints(
  points: EditorPoint[],
  requireClosed: boolean,
): GeometryValidation {
  const errors: string[] = [];
  if (points.length < MIN_BOUNDARY_POINTS) {
    errors.push(`Region needs at least ${MIN_BOUNDARY_POINTS} points.`);
  }
  if (points.length > MAX_BOUNDARY_POINTS) {
    errors.push(`Region allows at most ${MAX_BOUNDARY_POINTS} points.`);
  }
  const ids = points.map((point) => point.id);
  if (new Set(ids).size !== ids.length) {
    errors.push("Boundary points must have unique ids.");
  }
  const orders = points.map((point) => point.order_index);
  const sorted = [...orders].sort((a, b) => a - b);
  if (sorted.some((order, index) => order !== index) || new Set(orders).size !== orders.length) {
    errors.push("Boundary points must be ordered 0..n-1 without gaps.");
  }
  if (
    points.some(
      (point) =>
        !Number.isFinite(point.x) ||
        !Number.isFinite(point.y) ||
        !Number.isFinite(point.z) ||
        !isInModelRange(point.x) ||
        !isInModelRange(point.y) ||
        !isInModelRange(point.z),
    )
  ) {
    errors.push("Every point must sit inside the model coordinate range [-2, 2].");
  }
  for (let i = 0; i < points.length; i += 1) {
    const current = points[i];
    const next = points[(i + 1) % points.length];
    if (current === undefined || next === undefined) continue;
    const distance = Math.hypot(current.x - next.x, current.y - next.y, current.z - next.z);
    if (distance < 1e-9) {
      errors.push("Consecutive boundary points must not coincide.");
      break;
    }
  }
  if (requireClosed) {
    const areas = polygonProjectedAreas(points);
    if (Math.max(areas.xy, areas.xz, areas.yz) < 1e-9) {
      errors.push("Region boundary is degenerate: all points lie on one line.");
    }
    if (hasSelfIntersection(points)) {
      errors.push("Region boundary crosses itself. Move a point to untangle it.");
    }
  }
  return { valid: errors.length === 0, errors };
}

/** Close-time validation: closed polygon with the full geometry contract. */
export function validateClosedRegion(points: EditorPoint[]): GeometryValidation {
  return validateBoundaryPoints(points, true);
}

/** Save-time validation for an editor region: must be closed and clean. */
export function validateRegionForSave(region: EditorRegion): GeometryValidation {
  if (!region.closed) {
    return { valid: false, errors: ["Close the region before saving."] };
  }
  return validateClosedRegion(region.points);
}

export interface SavePayload {
  regionId: string | null;
  regionCode: RegionCode;
  sourceKind: "model";
  sourceReferenceId: string;
  sourceRevision: number;
  coordinateFrameVersion: "graftvision-model-normalization-v1";
  authoringMethod: "manual_draw";
  regionStatus: "draft" | "review";
  boundaryPoints: EditorPoint[];
  expectedRevision: number;
}

/**
 * Build the REGION-001 save payload for an editor region. Throws with the
 * geometry errors when the region is not saveable — the panel surfaces
 * those errors instead of sending an invalid save.
 */
export function toSavePayload(
  region: EditorRegion,
  options: {
    modelPackageId: string;
    geometryRevision: number;
    regionStatus: "draft" | "review";
  },
): SavePayload {
  const validation = validateRegionForSave(region);
  if (!validation.valid) {
    throw new Error(validation.errors.join(" "));
  }
  return {
    regionId: region.savedVersionId === null ? null : region.id,
    regionCode: region.code,
    sourceKind: "model",
    sourceReferenceId: options.modelPackageId,
    sourceRevision: options.geometryRevision,
    coordinateFrameVersion: "graftvision-model-normalization-v1",
    authoringMethod: "manual_draw",
    regionStatus: options.regionStatus,
    boundaryPoints: region.points,
    expectedRevision: region.expectedRevision,
  };
}

/** True when a server failure is a revision conflict: someone else saved first. */
export function isConflictError(message: string): boolean {
  return message.includes("CONFLICT");
}

/** True when a server failure is an authorisation denial. */
export function isDeniedError(message: string): boolean {
  return message.includes("DENIED");
}

/** Screen-reader summary of one region (labels + pattern, never colour alone). */
export function describeRegion(region: EditorRegion): string {
  const label = REGION_LABELS[region.code];
  const pattern = REGION_PATTERNS[region.code].description;
  const visibility = region.hidden ? "hidden" : "visible";
  const shape = region.closed ? "closed" : "open";
  const saved =
    region.savedVersionId === null ? "unsaved" : `saved revision ${region.expectedRevision}`;
  return `${label}, ${pattern}, ${region.points.length} points, ${shape}, ${visibility}, ${region.status}, ${saved}.`;
}

/**
 * Convert a 3D-model hit (world coordinates) into normalised model
 * coordinates for the region boundary: centre on the model's bounding-box
 * centre, scale by its radius, clamp to the REGION-001 [-2, 2] range.
 * The viewer never measures: these coordinates are a manual marking on a
 * relative-scale model, not millimetres.
 */
export function toNormalizedModelPoint(
  world: { x: number; y: number; z: number },
  frame: { center: { x: number; y: number; z: number }; radius: number },
): { x: number; y: number; z: number } {
  const radius = frame.radius > 0 ? frame.radius : 1;
  return {
    x: clampCoordinate((world.x - frame.center.x) / radius),
    y: clampCoordinate((world.y - frame.center.y) / radius),
    z: clampCoordinate((world.z - frame.center.z) / radius),
  };
}

/** 3D-overlay projection of an editor region (hidden regions are skipped by the viewer). */
export interface RegionOverlay {
  id: string;
  code: RegionCode;
  points: EditorPoint[];
  closed: boolean;
  hidden: boolean;
  color: string;
  pattern: string;
}

export function toRegionOverlay(region: EditorRegion): RegionOverlay {
  return {
    id: region.id,
    code: region.code,
    points: region.points,
    closed: region.closed,
    hidden: region.hidden,
    color: REGION_COLORS[region.code],
    pattern: REGION_PATTERNS[region.code].pattern,
  };
}

export interface SavedRegionInput {
  regionId: string;
  code: RegionCode;
  revision: number;
  lifecycleState: EditorLifecycleState;
  currentVersionId: string;
  status: EditorRegionStatus;
  boundaryPoints: EditorPoint[];
}

/** Convert server read rows into editor regions (clean state, no history). */
export function regionsFromServer(rows: readonly SavedRegionInput[]): EditorRegion[] {
  return rows.map((row) => ({
    id: row.regionId,
    code: row.code,
    points: row.boundaryPoints,
    closed: true,
    hidden: false,
    status: row.status,
    lifecycleState: row.lifecycleState,
    savedVersionId: row.currentVersionId,
    expectedRevision: row.revision,
    dirty: false,
  }));
}
