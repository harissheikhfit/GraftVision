"use client";

import { useCallback, useEffect, useRef, useState } from "react";

import { toNormalizedModelPoint, type RegionOverlay } from "./region-editor";

// Type-only imports: fully erased at compile time, so three.js is never
// loaded at module scope and this component stays SSR-safe. The runtime
// modules are loaded dynamically after the user clicks "Load model".
import type * as Three from "three";
import type { OrbitControls } from "three/examples/jsm/controls/OrbitControls.js";
import type { GLTFLoader } from "three/examples/jsm/loaders/GLTFLoader.js";
import type { PLYLoader } from "three/examples/jsm/loaders/PLYLoader.js";

const pointCloudModes = new Set(["sparse_point_cloud", "dense_point_cloud"]);
const supportedModes = new Set([
  "synthetic_mesh",
  "sparse_point_cloud",
  "dense_point_cloud",
  "surface_mesh",
]);

type SupportedModelMode =
  "synthetic_mesh" | "sparse_point_cloud" | "dense_point_cloud" | "surface_mesh";
type ViewerStatus =
  "idle" | "loading" | "available" | "denied" | "expired" | "failed" | "unsupported" | "noWebgl";

/** Static package summary shown when the 3D scene cannot be mounted. */
export interface ModelViewerSummary {
  readonly modeLabel: string;
  readonly engineName: string;
  readonly engineVersion: string;
  readonly geometryRevision: number;
}

/** True when this browser can create a WebGL context for the 3D scene. */
function webglAvailable(): boolean {
  if (typeof document === "undefined") {
    return false;
  }
  try {
    const canvas = document.createElement("canvas");
    return canvas.getContext("webgl2") !== null || canvas.getContext("webgl") !== null;
  } catch {
    return false;
  }
}

function isSupportedMode(mode: string): mode is SupportedModelMode {
  return supportedModes.has(mode);
}

const PRESET_VIEW_NAMES = ["front", "left", "right", "rear", "top", "crown", "donor"] as const;

type PresetViewName = (typeof PRESET_VIEW_NAMES)[number];

/** Runtime chrome for the mounted scene. */
interface ModelViewerApi {
  goToView(name: PresetViewName): void;
  resetCamera(): void;
  fitToView(): void;
  setWireframe(enabled: boolean): void;
  setPointSize(size: number): void;
  setAutoRotate(enabled: boolean): void;
  /** REGION-002: tap-to-place picking while a region is open for drawing. */
  setPickingEnabled(enabled: boolean): void;
  /** REGION-002: rebuild the region boundary overlays. */
  setRegionOverlays(overlays: readonly RegionOverlay[]): void;
}

export function ModelViewer({
  modelPackageId,
  mode,
  summary,
  pickingEnabled = false,
  onPickPoint,
  regionOverlays = [],
}: {
  readonly modelPackageId: string;
  readonly mode: string;
  readonly summary?: ModelViewerSummary;
  readonly scanSessionId?: string;
  readonly analyzerHandoffId?: string;
  readonly consultationId?: string;
  readonly patientId?: string;
  readonly annotationPackageId?: string;
  readonly annotationPackageRevision?: number;
  /** REGION-002: when true, a click (not a drag) on the model places a region point. */
  readonly pickingEnabled?: boolean;
  /** REGION-002: receives normalised model coordinates for a picked point. */
  readonly onPickPoint?: (point: { x: number; y: number; z: number }) => void;
  /** REGION-002: editor regions drawn as boundary overlays on the model. */
  readonly regionOverlays?: readonly RegionOverlay[];
}) {
  const host = useRef<HTMLDivElement>(null);
  const viewerApiRef = useRef<ModelViewerApi | null>(null);
  const disposeSceneRef = useRef<(() => void) | null>(null);
  const onPickPointRef = useRef(onPickPoint);
  const pickingEnabledRef = useRef(pickingEnabled);
  const regionOverlaysRef = useRef(regionOverlays);
  useEffect(() => {
    onPickPointRef.current = onPickPoint;
    pickingEnabledRef.current = pickingEnabled;
    regionOverlaysRef.current = regionOverlays;
  }, [onPickPoint, pickingEnabled, regionOverlays]);
  const [pointSize, setPointSize] = useState(2);
  const [wireframe, setWireframe] = useState(false);
  const [autoRotate, setAutoRotate] = useState(false);
  const [status, setStatus] = useState<ViewerStatus>(
    isSupportedMode(mode) ? "idle" : "unsupported",
  );

  const isPointCloud = pointCloudModes.has(mode);
  const isAvailable = status === "available";

  // Tear down the WebGL scene on unmount.
  useEffect(() => {
    return () => {
      viewerApiRef.current = null;
      disposeSceneRef.current?.();
      disposeSceneRef.current = null;
    };
  }, []);

  // Re-apply chrome state to the live scene.
  useEffect(() => {
    if (!isAvailable) {
      return;
    }
    const api = viewerApiRef.current;
    if (api === null) {
      return;
    }
    api.setWireframe(wireframe);
    api.setPointSize(pointSize);
    const reducedMotion =
      typeof window !== "undefined" &&
      typeof window.matchMedia === "function" &&
      window.matchMedia("(prefers-reduced-motion: reduce)").matches;
    api.setAutoRotate(autoRotate && !reducedMotion);
  }, [isAvailable, wireframe, pointSize, autoRotate]);

  // REGION-002: push picking + overlay state to the live scene.
  useEffect(() => {
    if (!isAvailable) {
      return;
    }
    viewerApiRef.current?.setPickingEnabled(pickingEnabled);
  }, [isAvailable, pickingEnabled]);
  useEffect(() => {
    if (!isAvailable) {
      return;
    }
    viewerApiRef.current?.setRegionOverlays(regionOverlays);
  }, [isAvailable, regionOverlays]);

  const loadModel = useCallback(async () => {
    if (!isSupportedMode(mode) || !host.current) {
      setStatus("unsupported");
      return;
    }
    if (!webglAvailable()) {
      setStatus("noWebgl");
      return;
    }

    setStatus("loading");
    // Drop any previous scene before loading a new one.
    viewerApiRef.current = null;
    disposeSceneRef.current?.();
    disposeSceneRef.current = null;

    try {
      const response = await fetch(`/api/model-packages/${modelPackageId}/artifact`, {
        cache: "no-store",
        credentials: "same-origin",
      });
      const payload = (await response.json().catch(() => null)) as { readonly url?: string } | null;

      if (!response.ok || !payload?.url) {
        setStatus(response.status === 401 || response.status === 403 ? "denied" : "failed");
        return;
      }

      const mount = host.current;
      if (mount === null) {
        setStatus("failed");
        return;
      }

      const three = await import("three");
      const { OrbitControls: OrbitControlsClass } =
        await import("three/examples/jsm/controls/OrbitControls.js");
      const { GLTFLoader: GLTFLoaderClass } =
        await import("three/examples/jsm/loaders/GLTFLoader.js");
      const { PLYLoader: PLYLoaderClass } = await import("three/examples/jsm/loaders/PLYLoader.js");

      if (host.current === null) {
        return;
      }
      const dispose = await mountModelScene(
        three,
        OrbitControlsClass,
        GLTFLoaderClass,
        PLYLoaderClass,
        mount,
        payload.url,
        mode,
        {
          onViewerApi: (api) => {
            viewerApiRef.current = api;
          },
          onPickPoint: (point) => {
            onPickPointRef.current?.(point);
          },
          // REGION-002: initialise picking + overlays at mount so they are
          // live the moment the scene appears (not after a passive effect).
          initialPickingEnabled: pickingEnabledRef.current,
          initialOverlays: regionOverlaysRef.current,
        },
      );
      disposeSceneRef.current = dispose;
      setStatus("available");
    } catch {
      setStatus("failed");
    }
  }, [mode, modelPackageId]);

  const statusText: Record<ViewerStatus, string> = {
    available: "Model loaded.",
    denied: "Model access is not available.",
    expired: "Model access expired. Request a fresh preview to continue.",
    failed: "The model could not be displayed safely.",
    idle: "Model preview has not been loaded.",
    loading: "Loading model preview.",
    noWebgl:
      "3D preview is not available: this device or browser does not support WebGL. The model summary below remains available.",
    unsupported: "This model format is not supported in the viewer.",
  };

  const showStaticFallback = !isAvailable && status !== "idle" && status !== "loading";

  const handleFullscreen = (): void => {
    const mount = host.current;
    if (mount === null) {
      return;
    }
    try {
      const request = mount.requestFullscreen?.bind(mount);
      void request?.();
    } catch {
      // Fullscreen is a convenience; failure keeps the inline viewer.
    }
  };

  return (
    <section aria-label="3D scalp model" className="gv-model-viewer">
      <p aria-live="polite" role="status">
        {statusText[status]}
      </p>
      {/* Clinical safety: the viewer is a visual preview, never a measurement
          authority. Distances, areas, and graft counts shown anywhere else in
          the workspace come from calibrated measurement records, not this view. */}
      <p className="gv-model-viewer__disclaimer" data-testid="model-viewer-disclaimer">
        Preview only — this viewer does not measure, diagnose, or approve treatment plans.
      </p>

      <div
        aria-label={`${mode.replaceAll("_", " ")} model viewport`}
        className="gv-model-viewer__viewport"
        ref={host}
      >
        {showStaticFallback && (
          <div className="gv-model-viewer__fallback" data-testid="model-viewer-static-fallback">
            <p>{statusText[status]}</p>
            {summary !== undefined && (
              <dl>
                <div>
                  <dt>Model</dt>
                  <dd>{summary.modeLabel}</dd>
                </div>
                <div>
                  <dt>Engine</dt>
                  <dd>
                    {summary.engineName} {summary.engineVersion}
                  </dd>
                </div>
                <div>
                  <dt>Revision</dt>
                  <dd>{summary.geometryRevision}</dd>
                </div>
              </dl>
            )}
          </div>
        )}
      </div>

      <div aria-label="Model viewer controls" className="gv-model-viewer__controls" role="group">
        <button
          disabled={status === "loading" || status === "unsupported"}
          onClick={() => void loadModel()}
          type="button"
        >
          {status === "expired" ? "Refresh preview" : status === "idle" ? "Load model" : "Retry"}
        </button>

        <button
          disabled={!isAvailable}
          onClick={() => {
            viewerApiRef.current?.fitToView();
          }}
          type="button"
        >
          Fit to view
        </button>
        <button
          disabled={!isAvailable}
          onClick={() => {
            viewerApiRef.current?.resetCamera();
          }}
          type="button"
        >
          Reset camera
        </button>

        {PRESET_VIEW_NAMES.map((preset) => (
          <button
            disabled={!isAvailable}
            key={preset}
            onClick={() => {
              viewerApiRef.current?.goToView(preset);
            }}
            type="button"
          >
            {preset.charAt(0).toUpperCase() + preset.slice(1)} view
          </button>
        ))}

        <button
          aria-pressed={autoRotate}
          disabled={!isAvailable}
          onClick={() => {
            setAutoRotate((enabled) => !enabled);
          }}
          type="button"
        >
          Auto-rotate
        </button>

        {!isPointCloud ? (
          <button
            aria-pressed={wireframe}
            disabled={!isAvailable}
            onClick={() => {
              setWireframe((value) => !value);
            }}
            type="button"
          >
            Wireframe
          </button>
        ) : (
          <label>
            Point size
            <input
              aria-label="Point size"
              disabled={!isAvailable}
              max="10"
              min="1"
              onChange={(event) => {
                setPointSize(Number(event.target.value));
              }}
              type="range"
              value={pointSize}
            />
          </label>
        )}

        <button disabled={!isAvailable} onClick={handleFullscreen} type="button">
          Fullscreen
        </button>
      </div>
    </section>
  );
}

interface MountSceneOptions {
  readonly onViewerApi: (api: ModelViewerApi) => void;
  /** REGION-002: receives a normalised point for a tap on the model surface. */
  readonly onPickPoint?: (point: { x: number; y: number; z: number }) => void;
  /** REGION-002: picking + overlays live from the moment the scene mounts. */
  readonly initialPickingEnabled?: boolean;
  readonly initialOverlays?: readonly RegionOverlay[];
}

/**
 * Build the three.js scene inside `mount` and load the model artifact.
 * Resolves with a dispose function once the model is on screen; rejects when
 * the artifact cannot be loaded or displayed safely.
 */
async function mountModelScene(
  three: typeof Three,
  OrbitControlsClass: typeof OrbitControls,
  GLTFLoaderClass: typeof GLTFLoader,
  PLYLoaderClass: typeof PLYLoader,
  mount: HTMLDivElement,
  artifactUrl: string,
  mode: SupportedModelMode,
  options: MountSceneOptions,
): Promise<() => void> {
  const width = mount.clientWidth || 640;
  const height = mount.clientHeight || 480;

  const renderer = new three.WebGLRenderer({ antialias: true, alpha: true });
  renderer.setPixelRatio(typeof window === "undefined" ? 1 : window.devicePixelRatio || 1);
  renderer.setSize(width, height);
  renderer.setClearColor(0x000000, 0);
  mount.appendChild(renderer.domElement);

  const scene = new three.Scene();
  const camera = new three.PerspectiveCamera(45, width / height, 0.01, 1000);

  const hemisphereLight = new three.HemisphereLight(0xffffff, 0x8a8f98, 1.1);
  scene.add(hemisphereLight);
  const directionalLight = new three.DirectionalLight(0xffffff, 1.4);
  directionalLight.position.set(2, 3, 2);
  scene.add(directionalLight);

  const modelRoot = new three.Group();
  scene.add(modelRoot);

  // Framing, derived from the loaded model's bounding box.
  const frame = { center: new three.Vector3(0, 0, 0), radius: 1 };
  const homePosition = new three.Vector3(0, 0.35, 2.6);
  const homeTarget = new three.Vector3(0, 0, 0);

  // REGION-002: region boundary overlays live in their own group so the
  // editor can rebuild them without touching the loaded model.
  const overlayGroup = new three.Group();
  scene.add(overlayGroup);
  let currentOverlays: readonly RegionOverlay[] = options.initialOverlays ?? [];
  let pickingEnabled = options.initialPickingEnabled ?? false;

  /** Rebuild the overlay group from the current editor regions. */
  function rebuildOverlays(): void {
    for (const child of [...overlayGroup.children]) {
      overlayGroup.remove(child);
      disposeRenderable(child);
    }
    for (const overlay of currentOverlays) {
      if (overlay.hidden || overlay.points.length < 2) continue;
      const worldPoints = overlay.points.map(
        (point) =>
          new three.Vector3(
            frame.center.x + point.x * frame.radius,
            frame.center.y + point.y * frame.radius,
            frame.center.z + point.z * frame.radius,
          ),
      );
      const geometry = new three.BufferGeometry();
      geometry.setFromPoints(worldPoints);
      const lineMaterial = new three.LineBasicMaterial({ color: overlay.color });
      const line = overlay.closed
        ? new three.LineLoop(geometry, lineMaterial)
        : new three.Line(geometry, lineMaterial);
      overlayGroup.add(line);
      const markerMaterial = new three.PointsMaterial({ color: overlay.color, size: 6 });
      overlayGroup.add(new three.Points(geometry, markerMaterial));
    }
  }

  const controls = new OrbitControlsClass(camera, renderer.domElement);
  controls.enableDamping = true;
  // Arrow-key panning for keyboard-only users; harmless where unsupported.
  controls.listenToKeyEvents(window);

  function frameModel(): void {
    const box = new three.Box3().setFromObject(modelRoot);
    box.getCenter(frame.center);
    const size = box.getSize(new three.Vector3());
    frame.radius = Math.max(size.x, size.y, size.z, 0.001) / 2;
    homeTarget.copy(frame.center);
    // Slightly above center height, face-on: the default clinical view.
    homePosition.set(
      frame.center.x,
      frame.center.y + frame.radius * 0.35,
      frame.center.z + frame.radius * 2.6,
    );
    camera.position.copy(homePosition);
    controls.target.copy(homeTarget);
    controls.update();
    // The frame is what maps normalised region coordinates to the scene:
    // re-project overlays once the real bounding box is known.
    rebuildOverlays();
  }

  function presetOffset(name: PresetViewName): [number, number, number] {
    switch (name) {
      case "front":
        return [0, 0.15, 2.2];
      case "rear":
        return [0, 0.15, -2.2];
      case "left":
        return [-2.2, 0.15, 0];
      case "right":
        return [2.2, 0.15, 0];
      case "top":
        return [0, 2.4, 0.25];
      case "crown":
        return [0, 1.4, -1.7];
      case "donor":
        return [0, -0.35, -2.3];
    }
  }

  // Smooth camera flight; manual interaction cancels the in-flight goal.
  let cameraGoal: { position: Three.Vector3; target: Three.Vector3 } | null = null;
  options.onViewerApi({
    goToView: (name) => {
      const [dx, dy, dz] = presetOffset(name);
      const r = frame.radius;
      cameraGoal = {
        position: new three.Vector3(
          frame.center.x + dx * r,
          frame.center.y + dy * r,
          frame.center.z + dz * r,
        ),
        target: frame.center.clone(),
      };
    },
    resetCamera: () => {
      cameraGoal = null;
      camera.position.copy(homePosition);
      controls.target.copy(homeTarget);
      controls.update();
    },
    fitToView: () => {
      cameraGoal = null;
      frameModel();
    },
    setWireframe: (enabled) => {
      modelRoot.traverse((object) => {
        if ("isMesh" in object) {
          const mesh = object as Three.Mesh;
          if (mesh.isMesh) {
            const material = mesh.material as Three.MeshStandardMaterial;
            if ("wireframe" in material) {
              material.wireframe = enabled;
            }
          }
        }
      });
    },
    setPointSize: (size) => {
      modelRoot.traverse((object) => {
        if ("isPoints" in object) {
          const points = object as Three.Points;
          if (points.isPoints) {
            const material = points.material as Three.PointsMaterial;
            if ("size" in material) {
              material.size = size;
            }
          }
        }
      });
    },
    setAutoRotate: (enabled) => {
      controls.autoRotate = enabled;
    },
    setPickingEnabled: (enabled) => {
      pickingEnabled = enabled;
      renderer.domElement.style.cursor = enabled ? "crosshair" : "";
    },
    setRegionOverlays: (overlays) => {
      currentOverlays = overlays;
      rebuildOverlays();
    },
  });
  controls.addEventListener("start", () => {
    cameraGoal = null;
  });

  // REGION-002 picking: a click that does not drag (orbit) raycasts into
  // the model and reports the hit as normalised region coordinates. Drags
  // keep orbiting; a miss reports nothing. Raycast failures never break
  // the viewer — picking is an editor convenience, not a measurement.
  const raycaster = new three.Raycaster();
  const pointerNDC = new three.Vector2();
  let pointerDownX = 0;
  let pointerDownY = 0;
  function handlePointerDown(event: PointerEvent): void {
    pointerDownX = event.clientX;
    pointerDownY = event.clientY;
  }
  function handlePointerUp(event: PointerEvent): void {
    if (!pickingEnabled) return;
    if (Math.hypot(event.clientX - pointerDownX, event.clientY - pointerDownY) > 6) return;
    const rect = renderer.domElement.getBoundingClientRect();
    if (rect.width === 0 || rect.height === 0) return;
    pointerNDC.set(
      ((event.clientX - rect.left) / rect.width) * 2 - 1,
      -((event.clientY - rect.top) / rect.height) * 2 + 1,
    );
    try {
      raycaster.setFromCamera(pointerNDC, camera);
      const hits = raycaster.intersectObjects(modelRoot.children, true);
      const hit = hits[0];
      if (hit === undefined) return;
      options.onPickPoint?.(
        toNormalizedModelPoint(
          { x: hit.point.x, y: hit.point.y, z: hit.point.z },
          { center: frame.center, radius: frame.radius },
        ),
      );
    } catch {
      // Picking must never break the viewer.
    }
  }
  renderer.domElement.addEventListener("pointerdown", handlePointerDown);
  renderer.domElement.addEventListener("pointerup", handlePointerUp);
  renderer.domElement.style.cursor = pickingEnabled ? "crosshair" : "";

  // Load the artifact. Point clouds arrive as PLY; meshes as GLB.
  if (pointCloudModes.has(mode)) {
    const geometry = await loadWith(new PLYLoaderClass(), artifactUrl);
    const material = new three.PointsMaterial({ color: 0xd8b89a, size: 2 });
    modelRoot.add(new three.Points(geometry, material));
  } else {
    const gltf = await loadWith(new GLTFLoaderClass(), artifactUrl);
    modelRoot.add(gltf.scene);
  }

  frameModel();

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
    renderer.domElement.removeEventListener("pointerdown", handlePointerDown);
    renderer.domElement.removeEventListener("pointerup", handlePointerUp);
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

interface CallbackLoader<T> {
  load(
    url: string,
    onLoad: (result: T) => void,
    onProgress?: unknown,
    onError?: (error: unknown) => void,
  ): void;
}

/** Promise wrapper around the three.js callback loaders. */
function loadWith<T>(loader: CallbackLoader<T>, url: string): Promise<T> {
  return new Promise<T>((resolve, reject) => {
    loader.load(url, resolve, undefined, reject);
  });
}

function disposeRenderable(object: Three.Object3D): void {
  if (!("geometry" in object) || !("material" in object)) {
    return;
  }
  const renderable = object as Three.Mesh | Three.Points;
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
