import { describe, expect, it } from "vitest";

import {
  REGION_CODES,
  REGION_LABELS,
  REGION_PATTERNS,
  canRedo,
  canUndo,
  createEditorPoint,
  describeRegion,
  editorReducer,
  emptyEditorState,
  hasSelfIntersection,
  isConflictError,
  isDeniedError,
  nudgePoint,
  polygonProjectedAreas,
  regionsFromServer,
  toNormalizedModelPoint,
  toRegionOverlay,
  toSavePayload,
  validateBoundaryPoints,
  validateClosedRegion,
  validateRegionForSave,
  KEYBOARD_NUDGE_MAP,
  KEYBOARD_NUDGE_STEP,
  KEYBOARD_NUDGE_STEP_LARGE,
  type EditorPoint,
  type EditorRegion,
} from "./region-editor";

function squarePoints(): EditorPoint[] {
  return [
    { id: "p1", order_index: 0, x: 0, y: 0, z: 0 },
    { id: "p2", order_index: 1, x: 1, y: 0, z: 0 },
    { id: "p3", order_index: 2, x: 1, y: 1, z: 0 },
    { id: "p4", order_index: 3, x: 0, y: 1, z: 0 },
  ];
}

function bowtiePoints(): EditorPoint[] {
  return [
    { id: "p1", order_index: 0, x: 0, y: 0, z: 0 },
    { id: "p2", order_index: 1, x: 1, y: 1, z: 0 },
    { id: "p3", order_index: 2, x: 1, y: 0, z: 0 },
    { id: "p4", order_index: 3, x: 0, y: 1, z: 0 },
  ];
}

function drawnState(): ReturnType<typeof editorReducer> {
  let state = emptyEditorState();
  state = editorReducer(state, { type: "START_REGION", code: "crown_region", id: "r1" });
  for (const point of squarePoints()) {
    state = editorReducer(state, { type: "ADD_POINT", point });
  }
  return state;
}

describe("region labels and patterns", () => {
  it("covers every region code with a label and a distinct pattern", () => {
    expect(REGION_CODES).toHaveLength(9);
    for (const code of REGION_CODES) {
      expect(REGION_LABELS[code]).toBeTruthy();
      expect(REGION_PATTERNS[code].pattern).toBeTruthy();
      expect(REGION_PATTERNS[code].description).toBeTruthy();
    }
    const patterns = REGION_CODES.map((code) => REGION_PATTERNS[code].pattern);
    expect(new Set(patterns).size).toBe(patterns.length);
  });
});

describe("editor reducer: draw / close / edit", () => {
  it("starts one open region and refuses a second open region", () => {
    let state = emptyEditorState();
    state = editorReducer(state, { type: "START_REGION", code: "crown_region", id: "r1" });
    expect(state.regions).toHaveLength(1);
    expect(state.activeRegionId).toBe("r1");
    const blocked = editorReducer(state, {
      type: "START_REGION",
      code: "mid_scalp_region",
      id: "r2",
    });
    expect(blocked.regions).toHaveLength(1);
  });

  it("refuses a second region with the same code (REGION-001 uniqueness)", () => {
    let state = drawnState();
    state = editorReducer(state, { type: "CLOSE_REGION" });
    const blocked = editorReducer(state, {
      type: "START_REGION",
      code: "crown_region",
      id: "r2",
    });
    expect(blocked.regions).toHaveLength(1);
  });

  it("adds points in order and ignores adds with no open region", () => {
    let state = emptyEditorState();
    state = editorReducer(state, {
      type: "ADD_POINT",
      point: { id: "p1", order_index: 0, x: 0, y: 0, z: 0 },
    });
    expect(state.regions).toHaveLength(0);

    state = drawnState();
    expect(state.regions[0]?.points.map((point) => point.order_index)).toEqual([0, 1, 2, 3]);
  });

  it("closes a valid region and refuses to close an invalid one", () => {
    let state = drawnState();
    state = editorReducer(state, { type: "CLOSE_REGION" });
    expect(state.regions[0]?.closed).toBe(true);

    let short = emptyEditorState();
    short = editorReducer(short, { type: "START_REGION", code: "crown_region", id: "r1" });
    short = editorReducer(short, {
      type: "ADD_POINT",
      point: { id: "p1", order_index: 0, x: 0, y: 0, z: 0 },
    });
    short = editorReducer(short, { type: "CLOSE_REGION" });
    expect(short.regions[0]?.closed).toBe(false);
  });

  it("moves a point, marks the region dirty, and ignores out-of-range moves", () => {
    let state = drawnState();
    state = editorReducer(state, { type: "CLOSE_REGION" });
    state = editorReducer(state, {
      type: "MOVE_POINT",
      regionId: "r1",
      pointId: "p2",
      x: 0.5,
      y: 0,
      z: 0,
    });
    expect(state.regions[0]?.points[1]?.x).toBe(0.5);
    expect(state.regions[0]?.dirty).toBe(true);

    const blocked = editorReducer(state, {
      type: "MOVE_POINT",
      regionId: "r1",
      pointId: "p2",
      x: 5,
      y: 0,
      z: 0,
    });
    expect(blocked.regions[0]?.points[1]?.x).toBe(0.5);
  });

  it("inserts and deletes points, reindexes, and reopens below four points", () => {
    let state = drawnState();
    state = editorReducer(state, { type: "CLOSE_REGION" });
    state = editorReducer(state, {
      type: "INSERT_POINT",
      regionId: "r1",
      afterOrderIndex: 0,
      point: { id: "p-new", order_index: 99, x: 0.5, y: 0, z: 0 },
    });
    expect(state.regions[0]?.points.map((point) => point.id)).toEqual([
      "p1",
      "p-new",
      "p2",
      "p3",
      "p4",
    ]);
    expect(state.regions[0]?.points.map((point) => point.order_index)).toEqual([0, 1, 2, 3, 4]);

    state = editorReducer(state, { type: "DELETE_POINT", regionId: "r1", pointId: "p-new" });
    state = editorReducer(state, { type: "DELETE_POINT", regionId: "r1", pointId: "p4" });
    expect(state.regions[0]?.points).toHaveLength(3);
    expect(state.regions[0]?.closed).toBe(false);
  });

  it("discards only unsaved regions", () => {
    let state = drawnState();
    state = editorReducer(state, { type: "DISCARD_REGION", regionId: "r1" });
    expect(state.regions).toHaveLength(0);

    state = drawnState();
    state = editorReducer(state, { type: "CLOSE_REGION" });
    state = editorReducer(state, {
      type: "APPLY_SAVED",
      regionId: "r1",
      versionId: "v1",
      revision: 1,
      status: "draft",
    });
    state = editorReducer(state, { type: "DISCARD_REGION", regionId: "r1" });
    expect(state.regions).toHaveLength(1);
  });

  it("hides without marking dirty and preserves an existing dirty flag", () => {
    let state = drawnState();
    state = editorReducer(state, { type: "CLOSE_REGION" });
    state = editorReducer(state, {
      type: "APPLY_SAVED",
      regionId: "r1",
      versionId: "v1",
      revision: 1,
      status: "draft",
    });
    state = editorReducer(state, { type: "TOGGLE_HIDDEN", regionId: "r1" });
    expect(state.regions[0]?.hidden).toBe(true);
    expect(state.regions[0]?.dirty).toBe(false);

    state = editorReducer(state, {
      type: "MOVE_POINT",
      regionId: "r1",
      pointId: "p1",
      x: 0.1,
      y: 0,
      z: 0,
    });
    state = editorReducer(state, { type: "TOGGLE_HIDDEN", regionId: "r1" });
    expect(state.regions[0]?.hidden).toBe(false);
    expect(state.regions[0]?.dirty).toBe(true);
  });
});

describe("editor reducer: undo / redo", () => {
  it("undoes and redoes point adds, and clears redo after a new action", () => {
    let state = drawnState();
    expect(canUndo(state)).toBe(true);
    state = editorReducer(state, { type: "UNDO" });
    expect(state.regions[0]?.points).toHaveLength(3);
    expect(canRedo(state)).toBe(true);
    state = editorReducer(state, { type: "REDO" });
    expect(state.regions[0]?.points).toHaveLength(4);

    state = editorReducer(state, { type: "UNDO" });
    state = editorReducer(state, {
      type: "MOVE_POINT",
      regionId: "r1",
      pointId: "p1",
      x: 0.2,
      y: 0,
      z: 0,
    });
    expect(canRedo(state)).toBe(false);
  });

  it("does nothing when the stacks are empty", () => {
    const state = emptyEditorState();
    expect(editorReducer(state, { type: "UNDO" })).toBe(state);
    expect(editorReducer(state, { type: "REDO" })).toBe(state);
  });
});

describe("editor reducer: server sync", () => {
  it("loads server regions clean and applies save results", () => {
    const loaded = editorReducer(emptyEditorState(), {
      type: "LOAD_REGIONS",
      regions: regionsFromServer([
        {
          regionId: "srv-1",
          code: "crown_region",
          revision: 2,
          lifecycleState: "active",
          currentVersionId: "v2",
          status: "review",
          boundaryPoints: squarePoints(),
        },
      ]),
    });
    expect(loaded.regions[0]?.dirty).toBe(false);
    expect(loaded.regions[0]?.expectedRevision).toBe(2);
    expect(loaded.regions[0]?.status).toBe("review");

    const saved = editorReducer(loaded, {
      type: "APPLY_SAVED",
      regionId: "srv-1",
      versionId: "v3",
      revision: 3,
      status: "review",
    });
    expect(saved.regions[0]?.expectedRevision).toBe(3);
    expect(saved.regions[0]?.savedVersionId).toBe("v3");
    expect(saved.regions[0]?.dirty).toBe(false);
  });

  it("marks archive and restore without touching history", () => {
    let state = drawnState();
    state = editorReducer(state, { type: "CLOSE_REGION" });
    state = editorReducer(state, { type: "MARK_ARCHIVED", regionId: "r1" });
    expect(state.regions[0]?.lifecycleState).toBe("archived");
    state = editorReducer(state, { type: "MARK_RESTORED", regionId: "r1" });
    expect(state.regions[0]?.lifecycleState).toBe("active");
  });
});

describe("geometry validation", () => {
  it("accepts a valid closed square", () => {
    expect(validateClosedRegion(squarePoints())).toEqual({ valid: true, errors: [] });
  });

  it("rejects too few points, bad ordering, duplicate ids, and out-of-range points", () => {
    expect(validateBoundaryPoints(squarePoints().slice(0, 3), false).valid).toBe(false);
    const badOrder = squarePoints();
    badOrder[1] = { ...badOrder[1]!, order_index: 9 };
    expect(validateBoundaryPoints(badOrder, false).valid).toBe(false);
    const dupId = squarePoints();
    dupId[1] = { ...dupId[1]!, id: "p1" };
    expect(validateBoundaryPoints(dupId, false).valid).toBe(false);
    const outOfRange = squarePoints();
    outOfRange[1] = { ...outOfRange[1]!, x: 2.5 };
    expect(validateBoundaryPoints(outOfRange, false).valid).toBe(false);
  });

  it("rejects degenerate collinear boundaries", () => {
    const collinear: EditorPoint[] = [
      { id: "p1", order_index: 0, x: 0, y: 0, z: 0 },
      { id: "p2", order_index: 1, x: 1, y: 0, z: 0 },
      { id: "p3", order_index: 2, x: 2, y: 0, z: 0 },
      { id: "p4", order_index: 3, x: 3, y: 0, z: 0 },
    ];
    const result = validateClosedRegion(collinear);
    expect(result.valid).toBe(false);
    expect(result.errors.some((error) => error.includes("degenerate"))).toBe(true);
  });

  it("rejects self-intersecting bowtie boundaries", () => {
    expect(hasSelfIntersection(bowtiePoints())).toBe(true);
    expect(hasSelfIntersection(squarePoints())).toBe(false);
    const result = validateClosedRegion(bowtiePoints());
    expect(result.valid).toBe(false);
    expect(result.errors.some((error) => error.includes("crosses itself"))).toBe(true);
  });

  it("accepts a concave but simple boundary", () => {
    const concave: EditorPoint[] = [
      { id: "p1", order_index: 0, x: 0, y: 0, z: 0 },
      { id: "p2", order_index: 1, x: 2, y: 0, z: 0 },
      { id: "p3", order_index: 2, x: 2, y: 2, z: 0 },
      { id: "p4", order_index: 3, x: 1, y: 1, z: 0 },
      { id: "p5", order_index: 4, x: 0, y: 2, z: 0 },
    ];
    expect(validateClosedRegion(concave).valid).toBe(true);
  });

  it("measures projected areas on all three planes", () => {
    const areas = polygonProjectedAreas(squarePoints());
    expect(areas.xy).toBeCloseTo(1, 9);
    expect(areas.xz).toBe(0);
    expect(areas.yz).toBe(0);
  });

  it("refuses to save an open region", () => {
    const region: EditorRegion = {
      id: "r1",
      code: "crown_region",
      points: squarePoints(),
      closed: false,
      hidden: false,
      status: "new",
      lifecycleState: "active",
      savedVersionId: null,
      expectedRevision: 0,
      dirty: true,
    };
    const result = validateRegionForSave(region);
    expect(result.valid).toBe(false);
    expect(result.errors).toEqual(["Close the region before saving."]);
  });
});

describe("keyboard alternative", () => {
  it("maps arrows and page keys to axes", () => {
    expect(KEYBOARD_NUDGE_MAP.ArrowLeft).toEqual({ axis: "x", direction: -1 });
    expect(KEYBOARD_NUDGE_MAP.ArrowUp).toEqual({ axis: "y", direction: 1 });
    expect(KEYBOARD_NUDGE_MAP.PageUp).toEqual({ axis: "z", direction: 1 });
    expect(KEYBOARD_NUDGE_STEP).toBe(0.05);
    expect(KEYBOARD_NUDGE_STEP_LARGE).toBe(0.25);
  });

  it("nudges by the step and clamps to the model range", () => {
    const point = createEditorPoint(0, 0, 0, 0);
    expect(nudgePoint(point, "x", KEYBOARD_NUDGE_STEP).x).toBeCloseTo(0.05, 9);
    expect(nudgePoint(point, "x", -KEYBOARD_NUDGE_STEP_LARGE).x).toBeCloseTo(-0.25, 9);
    const edge = { ...point, x: 2 };
    expect(nudgePoint(edge, "x", KEYBOARD_NUDGE_STEP).x).toBe(2);
  });
});

describe("save payload and server error mapping", () => {
  it("binds the save to the model package and geometry revision", () => {
    const region: EditorRegion = {
      id: "r1",
      code: "crown_region",
      points: squarePoints(),
      closed: true,
      hidden: false,
      status: "new",
      lifecycleState: "active",
      savedVersionId: null,
      expectedRevision: 0,
      dirty: true,
    };
    expect(
      toSavePayload(region, {
        modelPackageId: "model-1",
        geometryRevision: 3,
        regionStatus: "review",
      }),
    ).toMatchObject({
      regionId: null,
      regionCode: "crown_region",
      sourceKind: "model",
      sourceReferenceId: "model-1",
      sourceRevision: 3,
      coordinateFrameVersion: "graftvision-model-normalization-v1",
      authoringMethod: "manual_draw",
      regionStatus: "review",
      expectedRevision: 0,
    });
  });

  it("throws geometry errors instead of building an invalid payload", () => {
    const region: EditorRegion = {
      id: "r1",
      code: "crown_region",
      points: squarePoints(),
      closed: false,
      hidden: false,
      status: "new",
      lifecycleState: "active",
      savedVersionId: null,
      expectedRevision: 0,
      dirty: true,
    };
    expect(() =>
      toSavePayload(region, { modelPackageId: "m", geometryRevision: 1, regionStatus: "draft" }),
    ).toThrow("Close the region before saving.");
  });

  it("classifies conflict and denial errors", () => {
    expect(isConflictError("REGION_REVISION_CONFLICT")).toBe(true);
    expect(isConflictError("REGION_GEOMETRY_INVALID")).toBe(false);
    expect(isDeniedError("REGION_ACCESS_DENIED")).toBe(true);
    expect(isDeniedError("REGION_REVISION_CONFLICT")).toBe(false);
  });
});

describe("descriptions, overlays, and picking math", () => {
  it("describes a region with label and pattern, never colour alone", () => {
    const region: EditorRegion = {
      id: "r1",
      code: "crown_region",
      points: squarePoints(),
      closed: true,
      hidden: false,
      status: "draft",
      lifecycleState: "active",
      savedVersionId: "v1",
      expectedRevision: 1,
      dirty: false,
    };
    const text = describeRegion(region);
    expect(text).toContain("Crown");
    expect(text).toContain("Dotted fill");
    expect(text).toContain("4 points");
    expect(text).toContain("closed");
  });

  it("builds viewer overlays with colour plus pattern", () => {
    const region: EditorRegion = {
      id: "r1",
      code: "exclusion_region",
      points: squarePoints(),
      closed: true,
      hidden: false,
      status: "draft",
      lifecycleState: "active",
      savedVersionId: null,
      expectedRevision: 0,
      dirty: true,
    };
    const overlay = toRegionOverlay(region);
    expect(overlay.pattern).toBe("x-hatch");
    expect(overlay.color).toBeTruthy();
  });

  it("normalises a model hit around the bounding-box frame and clamps", () => {
    const point = toNormalizedModelPoint(
      { x: 1, y: 2, z: -1 },
      { center: { x: 0, y: 0, z: 0 }, radius: 2 },
    );
    expect(point).toEqual({ x: 0.5, y: 1, z: -0.5 });
    const clamped = toNormalizedModelPoint(
      { x: 100, y: 0, z: 0 },
      { center: { x: 0, y: 0, z: 0 }, radius: 1 },
    );
    expect(clamped.x).toBe(2);
  });
});
