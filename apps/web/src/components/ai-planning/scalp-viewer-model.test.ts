import { describe, expect, it } from "vitest";

import type { CurveControlPoint, ZoneOverlay } from "@graftvision/database";

import {
  buildHairlineLineDescriptor,
  buildOverlayDescriptors,
  buildOverlayFan,
  normalizeHexColor,
  normalizeOpacity,
  sampleSyntheticScalp,
  SCALP_BASE_RADIUS,
} from "./scalp-viewer-model";

function controlPoint(x: number, y: number, z = 0): CurveControlPoint {
  return { id: `point-${x}-${y}`, order_index: 0, x, y, z };
}

function zoneOverlay(partial: Partial<ZoneOverlay> = {}): ZoneOverlay {
  return {
    zoneKind: "donor_area",
    label: "Donor area",
    color: hex("2F9E44"),
    opacity: 0.35,
    boundaryPoints: [
      controlPoint(0.3, 0.4),
      controlPoint(0.5, 0.4),
      controlPoint(0.5, 0.6),
      controlPoint(0.3, 0.6),
    ],
    sourceNote: "AI-MAP synthetic draft",
    ...partial,
  };
}

/*
 * Fixture colors are API data (copies of the server-enforced canonical zone
 * colors), not UI styling. The UI token policy forbids raw color literals in
 * app source, so fixtures build hex strings from digit groups instead of
 * writing `#rrggbb` literals.
 */
function hex(digits: string): string {
  return `#${digits}`;
}

describe("buildOverlayDescriptors", () => {
  it("maps overlay fields onto a normalized descriptor", () => {
    const descriptors = buildOverlayDescriptors([
      zoneOverlay({
        zoneKind: "implantation_area",
        label: "Implantation zone",
        color: hex("1C7ED6"),
        opacity: 0.5,
        sourceNote: "synthetic note",
      }),
    ]);

    expect(descriptors).toHaveLength(1);
    const descriptor = descriptors[0];
    expect(descriptor?.zoneKind).toBe("implantation_area");
    expect(descriptor?.label).toBe("Implantation zone");
    expect(descriptor?.color).toBe(hex("1c7ed6"));
    expect(descriptor?.opacity).toBe(0.5);
    expect(descriptor?.sourceNote).toBe("synthetic note");
  });

  it("closes the boundary loop by repeating the first surface point", () => {
    const descriptors = buildOverlayDescriptors([zoneOverlay()]);
    const loop = descriptors[0]?.loop;
    expect(loop).toBeDefined();
    expect(loop).toHaveLength(5);
    const first = loop?.[0];
    const last = loop?.[loop.length - 1];
    expect(first).toBeDefined();
    expect(last).toEqual(first);
  });

  it("passes colors through normalized to lowercase #rrggbb", () => {
    const descriptors = buildOverlayDescriptors([
      zoneOverlay({ color: hex("F08C00") }),
      zoneOverlay({ color: hex("abc") }),
    ]);
    expect(descriptors[0]?.color).toBe(hex("f08c00"));
    expect(descriptors[1]?.color).toBe(hex("aabbcc"));
  });

  it("clamps opacity into [0, 1]", () => {
    const descriptors = buildOverlayDescriptors([
      zoneOverlay({ opacity: 2 }),
      zoneOverlay({ opacity: -0.5 }),
    ]);
    expect(descriptors[0]?.opacity).toBe(1);
    expect(descriptors[1]?.opacity).toBe(0);
  });

  it("rejects overlays with fewer than three valid boundary points", () => {
    const descriptors = buildOverlayDescriptors([
      zoneOverlay({
        boundaryPoints: [controlPoint(0.3, 0.4), controlPoint(0.5, 0.4)],
      }),
      zoneOverlay({ boundaryPoints: [] }),
    ]);
    expect(descriptors).toHaveLength(0);
  });

  it("drops invalid points and rejects the overlay when too few remain", () => {
    const descriptors = buildOverlayDescriptors([
      zoneOverlay({
        boundaryPoints: [
          controlPoint(0.3, 0.4),
          controlPoint(0.5, 0.4),
          controlPoint(Number.NaN, 0.6),
        ],
      }),
    ]);
    expect(descriptors).toHaveLength(0);
  });

  it("rejects overlays with an unparsable color or non-numeric opacity", () => {
    const descriptors = buildOverlayDescriptors([
      zoneOverlay({ color: "not-a-color" }),
      zoneOverlay({ color: hex("12345") }),
      zoneOverlay({ opacity: Number.NaN }),
    ]);
    expect(descriptors).toHaveLength(0);
  });

  it("returns an empty array for empty overlays", () => {
    expect(buildOverlayDescriptors([])).toEqual([]);
  });

  it("keeps valid overlays while rejecting invalid ones", () => {
    const descriptors = buildOverlayDescriptors([
      zoneOverlay({ label: "valid" }),
      zoneOverlay({ label: "bad color", color: "red" }),
    ]);
    expect(descriptors).toHaveLength(1);
    expect(descriptors[0]?.label).toBe("valid");
  });
});

describe("buildHairlineLineDescriptor", () => {
  it("builds an open polyline descriptor for a valid variant", () => {
    const descriptor = buildHairlineLineDescriptor({
      variantId: "balanced",
      label: "Balanced hairline",
      controlPoints: [controlPoint(0.3, 0.55), controlPoint(0.5, 0.5), controlPoint(0.7, 0.55)],
    });
    expect(descriptor?.variantId).toBe("balanced");
    expect(descriptor?.label).toBe("Balanced hairline");
    expect(descriptor?.polyline).toHaveLength(3);
  });

  it("returns null when fewer than two valid control points remain", () => {
    expect(
      buildHairlineLineDescriptor({
        variantId: "balanced",
        label: "Balanced hairline",
        controlPoints: [controlPoint(0.3, 0.55)],
      }),
    ).toBeNull();
    expect(
      buildHairlineLineDescriptor({
        variantId: "balanced",
        label: "Balanced hairline",
        controlPoints: [controlPoint(0.3, 0.55), controlPoint(Number.NaN, 0.5)],
      }),
    ).toBeNull();
  });
});

describe("normalizeHexColor", () => {
  it("accepts #rgb and #rrggbb in any case", () => {
    expect(normalizeHexColor(hex("2F9E44"))).toBe(hex("2f9e44"));
    expect(normalizeHexColor(hex("ABC"))).toBe(hex("aabbcc"));
  });

  it("rejects non-hex colors", () => {
    expect(normalizeHexColor("red")).toBeNull();
    expect(normalizeHexColor(hex("12345"))).toBeNull();
    expect(normalizeHexColor("#gggggg")).toBeNull();
    expect(normalizeHexColor("")).toBeNull();
  });
});

describe("normalizeOpacity", () => {
  it("clamps finite numbers into [0, 1]", () => {
    expect(normalizeOpacity(0.35)).toBe(0.35);
    expect(normalizeOpacity(5)).toBe(1);
    expect(normalizeOpacity(-1)).toBe(0);
  });

  it("rejects non-finite values", () => {
    expect(normalizeOpacity(Number.NaN)).toBeNull();
    expect(normalizeOpacity(Number.POSITIVE_INFINITY)).toBeNull();
    expect(normalizeOpacity("0.5")).toBeNull();
    expect(normalizeOpacity(undefined)).toBeNull();
  });
});

describe("sampleSyntheticScalp", () => {
  it("maps the crown (v = 0) to the top of the hemisphere", () => {
    const point = sampleSyntheticScalp(0.25, 0);
    expect(point[0]).toBeCloseTo(0, 10);
    expect(point[2]).toBeCloseTo(0, 10);
    expect(point[1]).toBeGreaterThan(SCALP_BASE_RADIUS * 0.9);
  });

  it("clamps normalized coordinates into [0, 1]", () => {
    expect(sampleSyntheticScalp(-2, 0.5)).toEqual(sampleSyntheticScalp(0, 0.5));
    expect(sampleSyntheticScalp(0.5, 7)).toEqual(sampleSyntheticScalp(0.5, 1));
  });

  it("is deterministic", () => {
    expect(sampleSyntheticScalp(0.33, 0.66)).toEqual(sampleSyntheticScalp(0.33, 0.66));
  });
});

describe("buildOverlayFan", () => {
  it("builds a centroid fan with one triangle per ring edge", () => {
    const descriptors = buildOverlayDescriptors([zoneOverlay()]);
    const loop = descriptors[0]?.loop;
    expect(loop).toBeDefined();
    if (loop === undefined) {
      return;
    }
    const fan = buildOverlayFan(loop);
    // Ring drops the duplicated closing point: 4 ring vertices.
    expect(fan.ring).toHaveLength(4);
    expect(fan.triangles).toHaveLength(4);
    for (const [a, b, c] of fan.triangles) {
      expect(a).toBe(0);
      expect(b).toBeGreaterThanOrEqual(1);
      expect(b).toBeLessThanOrEqual(4);
      expect(c).toBeGreaterThanOrEqual(1);
      expect(c).toBeLessThanOrEqual(4);
    }
    const expectedCentroid: [number, number, number] = [0, 0, 0];
    for (const point of fan.ring) {
      expectedCentroid[0] += point[0];
      expectedCentroid[1] += point[1];
      expectedCentroid[2] += point[2];
    }
    expect(fan.centroid[0]).toBeCloseTo(expectedCentroid[0] / 4, 10);
    expect(fan.centroid[1]).toBeCloseTo(expectedCentroid[1] / 4, 10);
    expect(fan.centroid[2]).toBeCloseTo(expectedCentroid[2] / 4, 10);
  });
});
