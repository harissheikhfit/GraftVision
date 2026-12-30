/**
 * Pure geometry model for the AI-assisted planning 3D scalp viewer.
 *
 * This module contains ALL of the viewer's geometry math (surface sampling,
 * overlay validation/normalization, fan triangulation) so it can be
 * unit-tested without WebGL. It must never import `three` — the React
 * component (`ScalpViewer.tsx`) is the only place that touches three.js,
 * loaded dynamically inside `useEffect` so the module stays SSR-safe.
 *
 * Coordinate frame: overlay `boundaryPoints` and hairline `controlPoints`
 * carry normalized coordinates. The (x, y) components address the synthetic
 * scalp surface parametrically:
 *   - u = x in [0, 1] maps to the azimuth angle around the head (0 → 2π)
 *   - v = y in [0, 1] maps to the polar angle from the crown (0) to the
 *     scalp rim (π/2)
 * The z component is not used for placement on the synthetic preview
 * surface; overlays are drawn as translucent patches floating just above
 * the surface.
 *
 * IMPORTANT: the surface defined here is a synthetic placeholder. Nothing
 * in this file represents a patient reconstruction.
 */

import type { CurveControlPoint, ZoneOverlay, ZoneOverlayKind } from "@graftvision/database";

/** 3D point as an [x, y, z] tuple. */
export type Vec3 = [number, number, number];

/** Base radius of the synthetic scalp hemisphere. */
export const SCALP_BASE_RADIUS = 1;

/** Radial lift applied to overlay patches so they float above the surface. */
export const OVERLAY_SURFACE_LIFT = 0.015;

/** Radial lift applied to hairline polylines (drawn above overlay patches). */
export const HAIRLINE_SURFACE_LIFT = 0.03;

/**
 * Smooth deterministic deformation factor for the synthetic scalp.
 * `polar` is the angle from the crown (0) to the rim (π/2); `azimuth`
 * wraps around the head (0 → 2π). Returns a multiplier close to 1.
 */
export function scalpDeformationFactor(polar: number, azimuth: number): number {
  return (
    1 +
    0.05 * Math.sin(3 * azimuth) * Math.sin(polar) +
    0.03 * Math.cos(2 * azimuth) * Math.sin(polar) * Math.sin(polar) -
    0.02 * Math.cos(polar)
  );
}

/**
 * Radius of the synthetic scalp surface at a (polar, azimuth) direction.
 */
export function scalpRadiusAt(polar: number, azimuth: number): number {
  return SCALP_BASE_RADIUS * scalpDeformationFactor(polar, azimuth);
}

/**
 * Sample a point on the synthetic scalp surface from normalized (u, v)
 * coordinates. Both inputs are clamped to [0, 1].
 */
export function sampleSyntheticScalp(u: number, v: number): Vec3 {
  const azimuth = clamp01(u) * Math.PI * 2;
  const polar = clamp01(v) * (Math.PI / 2);
  const radius = scalpRadiusAt(polar, azimuth);
  const sinPolar = Math.sin(polar);
  return [
    radius * sinPolar * Math.cos(azimuth),
    radius * Math.cos(polar),
    radius * sinPolar * Math.sin(azimuth),
  ];
}

/**
 * Offset a surface point outward along the (approximate) surface normal.
 * For this near-spherical synthetic surface the radial direction is a
 * good normal approximation.
 */
export function radialOffset(point: Vec3, distance: number): Vec3 {
  const length = Math.hypot(point[0], point[1], point[2]);
  if (length === 0) {
    return [0, distance, 0];
  }
  const scale = (length + distance) / length;
  return [point[0] * scale, point[1] * scale, point[2] * scale];
}

/** Normalized, validated render descriptor for one zone overlay. */
export interface OverlayDescriptor {
  readonly zoneKind: ZoneOverlayKind;
  readonly label: string;
  /** Normalized `#rrggbb` hex color. */
  readonly color: string;
  /** Opacity clamped to [0, 1]. */
  readonly opacity: number;
  /**
   * Closed boundary loop on the synthetic surface: the first point is
   * repeated at the end so renderers can treat it as a closed ring.
   */
  readonly loop: Vec3[];
  readonly sourceNote: string;
}

/** Normalized render descriptor for one hairline variant polyline. */
export interface HairlineLineDescriptor {
  readonly variantId: string;
  readonly label: string;
  /** Open polyline on the synthetic surface (no duplicated endpoints). */
  readonly polyline: Vec3[];
}

/** Minimal shape of a hairline variant accepted by the descriptor builder. */
export interface HairlineVariantInput {
  readonly variantId: string;
  readonly label: string;
  readonly controlPoints: readonly CurveControlPoint[];
}

/**
 * Triangle fan over a closed overlay loop, ready for indexed rendering.
 * Index 0 addresses the centroid; ring vertex `i` is at index `i + 1`.
 */
export interface OverlayFan {
  readonly centroid: Vec3;
  readonly ring: Vec3[];
  readonly triangles: Array<[number, number, number]>;
}

/**
 * Build a triangle fan for a closed overlay loop. The loop must already be
 * closed (first point repeated at the end, as produced by
 * `buildOverlayDescriptors`); the duplicated closing point is dropped from
 * the ring.
 */
export function buildOverlayFan(closedLoop: readonly Vec3[]): OverlayFan {
  const ring: Vec3[] = closedLoop.slice(0, -1).map((point) => [...point] as Vec3);
  const centroid: Vec3 = [0, 0, 0];
  for (const point of ring) {
    centroid[0] += point[0];
    centroid[1] += point[1];
    centroid[2] += point[2];
  }
  if (ring.length > 0) {
    centroid[0] /= ring.length;
    centroid[1] /= ring.length;
    centroid[2] /= ring.length;
  }
  const triangles: Array<[number, number, number]> = [];
  for (let i = 0; i < ring.length; i += 1) {
    triangles.push([0, i + 1, ((i + 1) % ring.length) + 1]);
  }
  return { centroid, ring, triangles };
}

/**
 * Normalize a CSS hex color to lowercase `#rrggbb`. Accepts `#rgb` and
 * `#rrggbb` (case-insensitive, surrounding whitespace tolerated). Returns
 * null for anything else.
 */
export function normalizeHexColor(color: string): string | null {
  const trimmed = color.trim();
  const shortDigits = /^#([0-9a-fA-F]{3})$/.exec(trimmed)?.[1];
  if (shortDigits !== undefined) {
    return `#${shortDigits
      .split("")
      .map((digit) => digit + digit)
      .join("")}`.toLowerCase();
  }
  const longDigits = /^#([0-9a-fA-F]{6})$/.exec(trimmed)?.[1];
  if (longDigits !== undefined) {
    return `#${longDigits.toLowerCase()}`;
  }
  return null;
}

/**
 * Validate an opacity value: must be a finite number; clamped to [0, 1].
 * Returns null when the value is not a finite number.
 */
export function normalizeOpacity(opacity: unknown): number | null {
  if (typeof opacity !== "number" || !Number.isFinite(opacity)) {
    return null;
  }
  return clamp01(opacity);
}

/** True when the control point carries finite numeric coordinates. */
export function isValidControlPoint(point: CurveControlPoint): boolean {
  return Number.isFinite(point.x) && Number.isFinite(point.y) && Number.isFinite(point.z);
}

/**
 * Map control points onto the synthetic surface. Invalid points
 * (non-finite coordinates) are dropped; (x, y) are clamped to the
 * normalized [0, 1] frame.
 */
export function mapPointsToSurface(points: readonly CurveControlPoint[]): Vec3[] {
  const mapped: Vec3[] = [];
  for (const point of points) {
    if (isValidControlPoint(point)) {
      mapped.push(sampleSyntheticScalp(point.x, point.y));
    }
  }
  return mapped;
}

/**
 * Build render descriptors for zone overlays. Overlays that cannot be
 * rendered are rejected (skipped): fewer than three valid boundary points,
 * an unparsable color, or a non-numeric opacity. Valid loops are closed by
 * repeating the first surface point at the end.
 */
export function buildOverlayDescriptors(overlays: readonly ZoneOverlay[]): OverlayDescriptor[] {
  const descriptors: OverlayDescriptor[] = [];
  for (const overlay of overlays) {
    const color = normalizeHexColor(overlay.color);
    const opacity = normalizeOpacity(overlay.opacity);
    if (color === null || opacity === null) {
      continue;
    }
    const surfacePoints = mapPointsToSurface(overlay.boundaryPoints);
    if (surfacePoints.length < 3) {
      continue;
    }
    const first = surfacePoints[0];
    const last = surfacePoints[surfacePoints.length - 1];
    if (first === undefined || last === undefined) {
      continue;
    }
    const loop: Vec3[] = pointsEqual(first, last)
      ? surfacePoints
      : [...surfacePoints, [first[0], first[1], first[2]]];
    descriptors.push({
      zoneKind: overlay.zoneKind,
      label: overlay.label,
      color,
      opacity,
      loop,
      sourceNote: overlay.sourceNote,
    });
  }
  return descriptors;
}

/**
 * Build a render descriptor for one hairline variant. Returns null when
 * the variant has fewer than two valid control points (a line needs at
 * least a start and an end).
 */
export function buildHairlineLineDescriptor(
  variant: HairlineVariantInput,
): HairlineLineDescriptor | null {
  const polyline = mapPointsToSurface(variant.controlPoints);
  if (polyline.length < 2) {
    return null;
  }
  return {
    variantId: variant.variantId,
    label: variant.label,
    polyline,
  };
}

function clamp01(value: number): number {
  if (value < 0) {
    return 0;
  }
  if (value > 1) {
    return 1;
  }
  return value;
}

function pointsEqual(a: Vec3, b: Vec3): boolean {
  return a[0] === b[0] && a[1] === b[1] && a[2] === b[2];
}

/**
 * Resolve a shared design-token color at runtime from a mounted element.
 * App source must not carry raw color literals (UI token policy), so the 3D
 * scene reads the token value from CSS instead of hard-coding it. Falls back
 * to a named CSS color when the token is unavailable (e.g. in tests).
 */
export function resolveCssToken(element: HTMLElement, token: string, fallback: string): string {
  const value = getComputedStyle(element).getPropertyValue(token).trim();
  return value === "" ? fallback : value;
}
