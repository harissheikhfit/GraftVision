"use client";

import { useEffect, useMemo, useRef, useState } from "react";

import type { CurveControlPoint, ZoneOverlay } from "@graftvision/database";

import {
  buildHairlineLineDescriptor,
  buildOverlayDescriptors,
  buildOverlayFan,
  HAIRLINE_SURFACE_LIFT,
  OVERLAY_SURFACE_LIFT,
  radialOffset,
  resolveCssToken,
  scalpDeformationFactor,
  SCALP_BASE_RADIUS,
  type OverlayDescriptor,
} from "./scalp-viewer-model";

// Type-only imports: fully erased at compile time, so three.js is never
// loaded at module scope and this component stays SSR-safe. The runtime
// module is loaded dynamically inside `useEffect`.
import type * as Three from "three";
import type { OrbitControls } from "three/examples/jsm/controls/OrbitControls.js";

/** Always-visible label marking the geometry as a synthetic placeholder. */
export const SYNTHETIC_GEOMETRY_BADGE =
  "Synthetic preview geometry — not the patient's reconstructed scalp";

/**
 * Named clinical camera presets. Free orbit/zoom/pan is always available;
 * presets jump to the views clinicians actually use (pattern from the 3D
 * competitor review: named views beat free orbit).
 */
export const SCALP_VIEW_NAMES = ["front", "top", "crown", "left", "right", "donor"] as const;

export type ScalpViewName = (typeof SCALP_VIEW_NAMES)[number];

/** Viewer chrome API: camera presets, layer visibility, auto-rotate. */
export interface ScalpViewerApi {
  goToView(name: ScalpViewName): void;
  setLayerVisible(layer: "hairline" | "zones", visible: boolean): void;
  setAutoRotate(enabled: boolean): void;
}

/** One hairline design variant shown as a line overlay on the scalp. */
export interface ScalpViewerHairlineVariant {
  readonly variantId: string;
  readonly label: string;
  readonly controlPoints: readonly CurveControlPoint[];
  /**
   * Display color for the variant's line overlay. This is data owned by the
   * server (the canonical front-hairline color), passed through as a prop —
   * app source must not carry raw color literals (UI token policy).
   */
  readonly lineColor: string;
}

export interface ScalpViewerProps {
  /** Zone overlays rendered as translucent patches above the surface. */
  readonly overlays: readonly ZoneOverlay[];
  /** Hairline variants rendered as line overlays; switched via the variant switcher. */
  readonly hairlineVariants: readonly ScalpViewerHairlineVariant[];
  /** Currently selected hairline variant id, or null when none is selected. */
  readonly selectedVariantId: string | null;
  readonly onVariantChange: (variantId: string) => void;
}

/**
 * 3D scalp viewer for AI-assisted planning (AI-PLAN-004).
 *
 * Renders a synthetic placeholder scalp (a deformed hemisphere) with zone
 * overlays and hairline variant line overlays. The placeholder geometry is
 * always badged as synthetic and must never be presented as a patient
 * reconstruction.
 *
 * three.js is loaded dynamically inside `useEffect` so this component is
 * SSR-safe; the module itself never imports three at the top level.
 */
export function ScalpViewer({
  overlays,
  hairlineVariants,
  selectedVariantId,
  onVariantChange,
}: ScalpViewerProps): React.JSX.Element {
  const mountRef = useRef<HTMLDivElement | null>(null);
  const resetViewRef = useRef<(() => void) | null>(null);
  const viewerApiRef = useRef<ScalpViewerApi | null>(null);
  const [viewerReady, setViewerReady] = useState(false);
  const [loadError, setLoadError] = useState<string | null>(null);
  // Viewer chrome state. Auto-rotate defaults off, and stays off when the
  // user prefers reduced motion.
  const [zonesVisible, setZonesVisible] = useState(true);
  const [hairlineVisible, setHairlineVisible] = useState(true);
  const [autoRotate, setAutoRotate] = useState(false);

  const overlayDescriptors = useMemo(() => buildOverlayDescriptors(overlays), [overlays]);

  const selectedVariant = useMemo(
    () => hairlineVariants.find((variant) => variant.variantId === selectedVariantId) ?? null,
    [hairlineVariants, selectedVariantId],
  );

  const selectedHairline = useMemo(
    () => (selectedVariant === null ? null : buildHairlineLineDescriptor(selectedVariant)),
    [selectedVariant],
  );

  useEffect(() => {
    let cancelled = false;
    let disposeScene: (() => void) | undefined;

    async function initViewer(): Promise<void> {
      const mount = mountRef.current;
      if (mount === null) {
        return;
      }
      try {
        const three = await import("three");
        const { OrbitControls: OrbitControlsClass } =
          await import("three/examples/jsm/controls/OrbitControls.js");
        if (cancelled || mountRef.current === null) {
          return;
        }
        const scalpColor = resolveCssToken(
          mountRef.current,
          "--gv-color-surface-elevated",
          "lightgray",
        );
        disposeScene = mountScene(three, OrbitControlsClass, mountRef.current, {
          overlays: overlayDescriptors,
          hairlinePolyline: selectedHairline?.polyline ?? null,
          hairlineColor: selectedVariant?.lineColor ?? null,
          scalpColor,
          onResetView: (reset) => {
            resetViewRef.current = reset;
          },
          onViewerApi: (api) => {
            viewerApiRef.current = api;
          },
        });
        setViewerReady(true);
        setLoadError(null);
      } catch (error) {
        if (!cancelled) {
          console.warn("ScalpViewer: 3D preview failed to initialize", error);
          setLoadError("3D preview is unavailable in this browser. Overlays are listed below.");
        }
      }
    }

    void initViewer();

    return () => {
      cancelled = true;
      resetViewRef.current = null;
      viewerApiRef.current = null;
      disposeScene?.();
    };
  }, [overlayDescriptors, selectedHairline, selectedVariant]);

  // Re-apply chrome state whenever the viewer is (re)mounted or a toggle
  // changes. The API is registered synchronously inside mountScene, before
  // viewerReady flips true, so this always finds it when ready.
  useEffect(() => {
    if (!viewerReady) {
      return;
    }
    const api = viewerApiRef.current;
    if (api === null) {
      return;
    }
    api.setLayerVisible("zones", zonesVisible);
    api.setLayerVisible("hairline", hairlineVisible);
    const reducedMotion =
      typeof window !== "undefined" &&
      typeof window.matchMedia === "function" &&
      window.matchMedia("(prefers-reduced-motion: reduce)").matches;
    api.setAutoRotate(autoRotate && !reducedMotion);
  }, [viewerReady, zonesVisible, hairlineVisible, autoRotate]);

  const handleResetView = (): void => {
    resetViewRef.current?.();
  };

  const handleGoToView = (name: ScalpViewName): void => {
    viewerApiRef.current?.goToView(name);
  };

  // ACCESSIBILITY-003: text equivalent of the 3D scene for screen readers.
  // The legend below lists the same overlays as DOM text; this label makes
  // the canvas mount itself describe its current state.
  const sceneSummary = `Synthetic 3D scalp preview. ${overlayDescriptors.length} zone overlay${overlayDescriptors.length === 1 ? "" : "s"}${
    selectedVariant !== null
      ? `, hairline variant ${selectedVariant.label}`
      : ", no hairline variant selected"
  }. Zones ${zonesVisible ? "shown" : "hidden"}, hairline ${hairlineVisible ? "shown" : "hidden"}. Camera presets and a text legend follow.`;

  return (
    <section aria-label="3D scalp viewer" data-testid="scalp-viewer">
      <div
        data-testid="scalp-viewer-badge"
        role="note"
        style={{
          backgroundColor: "var(--gv-color-ai-assisted-surface)",
          border: "1px solid var(--gv-color-ai-assisted-border)",
          borderRadius: 6,
          color: "var(--gv-color-ai-assisted-text)",
          fontSize: 13,
          fontWeight: 600,
          marginBottom: 8,
          padding: "8px 12px",
        }}
      >
        {SYNTHETIC_GEOMETRY_BADGE}
      </div>

      {/* role="img" only applies once the canvas exists; before that the
          plain-text fallback must stay readable (children of role="img"
          are presentational). */}
      <div
        ref={mountRef}
        data-testid="scalp-viewer-canvas-mount"
        role={viewerReady ? "img" : undefined}
        aria-label={viewerReady ? sceneSummary : undefined}
        style={{
          backgroundColor: "var(--gv-color-surface)",
          border: "1px solid var(--gv-color-border)",
          borderRadius: 8,
          height: 480,
          position: "relative",
          width: "100%",
        }}
      >
        {!viewerReady && (
          <div
            data-testid="scalp-viewer-fallback"
            style={{
              alignItems: "center",
              color: "var(--gv-color-text-muted)",
              display: "flex",
              fontSize: 14,
              height: "100%",
              justifyContent: "center",
              padding: 24,
              textAlign: "center",
              width: "100%",
            }}
          >
            {loadError ?? "Loading 3D preview…"}
          </div>
        )}
      </div>

      <div
        role="toolbar"
        aria-label="Camera preset views"
        data-testid="scalp-viewer-view-presets"
        style={{
          display: "flex",
          flexWrap: "wrap",
          gap: 8,
          marginTop: 12,
        }}
      >
        {SCALP_VIEW_NAMES.map((name) => (
          <button
            data-testid={`scalp-viewer-view-${name}`}
            disabled={!viewerReady}
            key={name}
            onClick={() => {
              handleGoToView(name);
            }}
            type="button"
          >
            {name.charAt(0).toUpperCase() + name.slice(1)}
          </button>
        ))}
      </div>

      <div
        role="toolbar"
        aria-label="Viewer layers"
        data-testid="scalp-viewer-layers"
        style={{
          display: "flex",
          flexWrap: "wrap",
          gap: 16,
          marginTop: 12,
        }}
      >
        <button
          aria-pressed={zonesVisible}
          data-testid="scalp-viewer-toggle-zones"
          onClick={() => {
            setZonesVisible((visible) => !visible);
          }}
          type="button"
        >
          Zones
        </button>
        {hairlineVariants.length > 0 && (
          <button
            aria-pressed={hairlineVisible}
            data-testid="scalp-viewer-toggle-hairline"
            onClick={() => {
              setHairlineVisible((visible) => !visible);
            }}
            type="button"
          >
            Hairline
          </button>
        )}
        <button
          aria-pressed={autoRotate}
          data-testid="scalp-viewer-toggle-rotate"
          onClick={() => {
            setAutoRotate((enabled) => !enabled);
          }}
          type="button"
        >
          Auto-rotate
        </button>
      </div>

      <div
        style={{
          display: "flex",
          flexWrap: "wrap",
          gap: 16,
          marginTop: 12,
        }}
      >
        <button
          data-testid="scalp-viewer-reset"
          disabled={!viewerReady}
          onClick={handleResetView}
          type="button"
        >
          Reset view
        </button>

        {hairlineVariants.length > 0 && (
          <div data-testid="scalp-viewer-variant-switcher">
            <span style={{ fontSize: 13, fontWeight: 600 }}>Hairline variant: </span>
            {hairlineVariants.map((variant) => (
              <button
                aria-pressed={variant.variantId === selectedVariantId}
                data-testid={`scalp-viewer-variant-${variant.variantId}`}
                key={variant.variantId}
                onClick={() => {
                  onVariantChange(variant.variantId);
                }}
                style={{ marginLeft: 8 }}
                type="button"
              >
                {variant.label}
              </button>
            ))}
          </div>
        )}
      </div>

      <div data-testid="scalp-viewer-legend" style={{ marginTop: 12 }}>
        <h3 style={{ fontSize: 14, margin: "0 0 8px" }}>Zone overlays</h3>
        {overlayDescriptors.length === 0 ? (
          <p style={{ color: "var(--gv-color-text-muted)", fontSize: 13 }}>
            No zone overlays to display.
          </p>
        ) : (
          <ul style={{ listStyle: "none", margin: 0, padding: 0 }}>
            {overlayDescriptors.map((descriptor) => (
              <OverlayLegendItem
                descriptor={descriptor}
                key={`${descriptor.zoneKind}-${descriptor.label}`}
              />
            ))}
          </ul>
        )}
        {selectedVariant !== null && selectedHairline !== null && (
          <p style={{ fontSize: 13, marginTop: 8 }}>
            <span
              aria-hidden="true"
              style={{
                backgroundColor: selectedVariant.lineColor,
                borderRadius: 2,
                display: "inline-block",
                height: 4,
                marginRight: 8,
                verticalAlign: "middle",
                width: 24,
              }}
            />
            Hairline variant: {selectedVariant.label}
          </p>
        )}
      </div>
    </section>
  );
}

function OverlayLegendItem({ descriptor }: { descriptor: OverlayDescriptor }): React.JSX.Element {
  return (
    <li
      data-testid={`scalp-viewer-legend-${descriptor.zoneKind}`}
      style={{ alignItems: "center", display: "flex", fontSize: 13, gap: 8 }}
      title={descriptor.sourceNote}
    >
      <span
        aria-hidden="true"
        style={{
          backgroundColor: descriptor.color,
          borderRadius: 3,
          display: "inline-block",
          height: 12,
          opacity: descriptor.opacity,
          width: 12,
        }}
      />
      {descriptor.label}
    </li>
  );
}

interface MountOptions {
  readonly overlays: readonly OverlayDescriptor[];
  readonly hairlinePolyline: ReadonlyArray<[number, number, number]> | null;
  /** Hairline line color (server-owned data); null hides the hairline line. */
  readonly hairlineColor: string | null;
  /** Synthetic scalp color, resolved from a design token at runtime. */
  readonly scalpColor: string;
  readonly onResetView: (reset: () => void) => void;
  readonly onViewerApi: (api: ScalpViewerApi) => void;
}

/**
 * Clinical camera presets: camera position and orbit target for each named
 * view. The scalp is a hemisphere of base radius SCALP_BASE_RADIUS centered
 * near (0, 0.45, 0); +z is the face direction, -z the donor side.
 */
const VIEW_PRESETS: Record<
  ScalpViewName,
  { position: [number, number, number]; target: [number, number, number] }
> = {
  front: { position: [0, 0.95, 2.7], target: [0, 0.45, 0] },
  top: { position: [0, 3.1, 0.45], target: [0, 0.3, 0] },
  crown: { position: [0, 2.3, -2.0], target: [0, 0.5, -0.25] },
  left: { position: [-2.7, 0.95, 0.35], target: [0, 0.45, 0] },
  right: { position: [2.7, 0.95, 0.35], target: [0, 0.45, 0] },
  donor: { position: [0, 1.05, -2.7], target: [0, 0.45, -0.25] },
};

/**
 * Build the three.js scene inside `mount`. All three.js access happens
 * here (called after the dynamic import), keeping the module scope free of
 * any three.js runtime import. Returns a dispose function for unmount
 * cleanup.
 */
function mountScene(
  three: typeof Three,
  OrbitControlsClass: typeof OrbitControls,
  mount: HTMLDivElement,
  options: MountOptions,
): () => void {
  const width = mount.clientWidth || 640;
  const height = mount.clientHeight || 480;

  const renderer = new three.WebGLRenderer({ antialias: true, alpha: true });
  renderer.setPixelRatio(typeof window === "undefined" ? 1 : window.devicePixelRatio || 1);
  renderer.setSize(width, height);
  renderer.setClearColor(0x000000, 0);
  mount.appendChild(renderer.domElement);

  const scene = new three.Scene();

  const camera = new three.PerspectiveCamera(45, width / height, 0.01, 100);
  const initialPosition = new three.Vector3(0.4, 1.15, 2.3);
  const initialTarget = new three.Vector3(0, 0.45, 0);
  camera.position.copy(initialPosition);

  const hemisphereLight = new three.HemisphereLight(0xffffff, 0x8a8f98, 1.1);
  scene.add(hemisphereLight);
  const directionalLight = new three.DirectionalLight(0xffffff, 1.4);
  directionalLight.position.set(2, 3, 2);
  scene.add(directionalLight);

  scene.add(buildSyntheticScalpMesh(three, options.scalpColor));

  // Layers are grouped so the chrome toggles can show/hide them without a
  // scene rebuild.
  const zoneGroup = new three.Group();
  const hairlineGroup = new three.Group();
  scene.add(zoneGroup);
  scene.add(hairlineGroup);

  for (const descriptor of options.overlays) {
    zoneGroup.add(buildOverlayMesh(three, descriptor));
    zoneGroup.add(buildOverlayBoundaryLine(three, descriptor));
  }

  if (options.hairlinePolyline !== null && options.hairlineColor !== null) {
    hairlineGroup.add(buildHairlineLine(three, options.hairlinePolyline, options.hairlineColor));
  }

  const controls = new OrbitControlsClass(camera, renderer.domElement);
  controls.target.copy(initialTarget);
  controls.enableDamping = true;
  controls.update();

  options.onResetView(() => {
    camera.position.copy(initialPosition);
    controls.target.copy(initialTarget);
    controls.update();
  });

  // Smooth camera flight for the named presets. Any manual interaction
  // (OrbitControls "start") cancels the in-flight goal so the user always
  // wins over the animation.
  let cameraGoal: { position: Three.Vector3; target: Three.Vector3 } | null = null;
  options.onViewerApi({
    goToView: (name) => {
      const preset = VIEW_PRESETS[name];
      cameraGoal = {
        position: new three.Vector3(preset.position[0], preset.position[1], preset.position[2]),
        target: new three.Vector3(preset.target[0], preset.target[1], preset.target[2]),
      };
    },
    setLayerVisible: (layer, visible) => {
      (layer === "zones" ? zoneGroup : hairlineGroup).visible = visible;
    },
    setAutoRotate: (enabled) => {
      controls.autoRotate = enabled;
    },
  });
  controls.addEventListener("start", () => {
    cameraGoal = null;
  });

  const resizeObserver =
    typeof ResizeObserver === "undefined"
      ? null
      : new ResizeObserver(() => {
          const nextWidth = mount.clientWidth || width;
          const nextHeight = mount.clientHeight || height;
          camera.aspect = nextWidth / nextHeight;
          camera.updateProjectionMatrix();
          renderer.setSize(nextWidth, nextHeight);
        });
  resizeObserver?.observe(mount);

  renderer.setAnimationLoop(() => {
    if (cameraGoal !== null) {
      camera.position.lerp(cameraGoal.position, 0.14);
      controls.target.lerp(cameraGoal.target, 0.14);
      if (camera.position.distanceTo(cameraGoal.position) < 0.01) {
        cameraGoal = null;
      }
    }
    controls.update();
    renderer.render(scene, camera);
  });

  return () => {
    resizeObserver?.disconnect();
    renderer.setAnimationLoop(null);
    controls.dispose();
    scene.traverse((object) => {
      disposeRenderable(object);
    });
    renderer.dispose();
    renderer.domElement.remove();
  };
}

/**
 * Dispose a scene node's GPU resources. Not every node carries geometry or
 * material (lights don't), so the `in` guards keep disposal safe for the
 * whole scene graph.
 */
function disposeRenderable(object: Three.Object3D): void {
  if (!("geometry" in object) || !("material" in object)) {
    return;
  }
  const renderable = object as Three.Mesh | Three.Line;
  renderable.geometry.dispose();
  const material = renderable.material;
  if (Array.isArray(material)) {
    for (const entry of material) {
      entry.dispose();
    }
  } else {
    material.dispose();
  }
}

/**
 * Synthetic placeholder scalp: a hemisphere deformed by the same
 * `scalpDeformationFactor` used in `scalp-viewer-model.ts`, so overlay
 * patches sampled from the model sit exactly on this surface.
 */
function buildSyntheticScalpMesh(three: typeof Three, scalpColor: string): Three.Mesh {
  const geometry = new three.SphereGeometry(
    SCALP_BASE_RADIUS,
    64,
    32,
    0,
    Math.PI * 2,
    0,
    Math.PI / 2,
  );
  const positionAttribute = geometry.getAttribute("position");
  if (!(positionAttribute instanceof three.BufferAttribute)) {
    throw new Error("ScalpViewer: unexpected scalp geometry layout");
  }
  for (let i = 0; i < positionAttribute.count; i += 1) {
    const x = positionAttribute.getX(i);
    const y = positionAttribute.getY(i);
    const z = positionAttribute.getZ(i);
    const polar = Math.acos(Math.min(1, Math.max(-1, y / SCALP_BASE_RADIUS)));
    const azimuth = Math.atan2(z, x);
    const scale = scalpDeformationFactor(polar, azimuth);
    positionAttribute.setXYZ(i, x * scale, y * scale, z * scale);
  }
  positionAttribute.needsUpdate = true;
  geometry.computeVertexNormals();
  const material = new three.MeshStandardMaterial({
    color: scalpColor,
    roughness: 0.95,
    metalness: 0,
  });
  return new three.Mesh(geometry, material);
}

function buildOverlayMesh(three: typeof Three, descriptor: OverlayDescriptor): Three.Mesh {
  const fan = buildOverlayFan(descriptor.loop);
  const liftedCentroid = radialOffset(fan.centroid, OVERLAY_SURFACE_LIFT);
  const vertices: number[] = [liftedCentroid[0], liftedCentroid[1], liftedCentroid[2]];
  for (const point of fan.ring) {
    const lifted = radialOffset(point, OVERLAY_SURFACE_LIFT);
    vertices.push(lifted[0], lifted[1], lifted[2]);
  }
  const geometry = new three.BufferGeometry();
  geometry.setAttribute("position", new three.Float32BufferAttribute(vertices, 3));
  geometry.setIndex(fan.triangles.flat());
  geometry.computeVertexNormals();
  const material = new three.MeshBasicMaterial({
    color: descriptor.color,
    transparent: true,
    opacity: descriptor.opacity,
    side: three.DoubleSide,
    depthWrite: false,
  });
  const mesh = new three.Mesh(geometry, material);
  mesh.renderOrder = 1;
  return mesh;
}

function buildOverlayBoundaryLine(
  three: typeof Three,
  descriptor: OverlayDescriptor,
): Three.LineLoop {
  const points = descriptor.loop.map((point) => {
    const lifted = radialOffset(point, OVERLAY_SURFACE_LIFT);
    return new three.Vector3(lifted[0], lifted[1], lifted[2]);
  });
  const geometry = new three.BufferGeometry().setFromPoints(points);
  const material = new three.LineBasicMaterial({
    color: descriptor.color,
    transparent: true,
    opacity: Math.min(1, descriptor.opacity + 0.25),
  });
  const line = new three.LineLoop(geometry, material);
  line.renderOrder = 2;
  return line;
}

function buildHairlineLine(
  three: typeof Three,
  polyline: ReadonlyArray<[number, number, number]>,
  lineColor: string,
): Three.Line {
  const points = polyline.map((point) => {
    const lifted = radialOffset(point, HAIRLINE_SURFACE_LIFT);
    return new three.Vector3(lifted[0], lifted[1], lifted[2]);
  });
  const geometry = new three.BufferGeometry().setFromPoints(points);
  const material = new three.LineBasicMaterial({ color: lineColor });
  const line = new three.Line(geometry, material);
  line.renderOrder = 3;
  return line;
}
