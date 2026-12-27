/**
 * Component test for ModelViewer. The `three` module, OrbitControls, and the
 * GLTF/PLY loaders are mocked so the component renders without WebGL; the
 * tests assert the status states, the newly-working viewer controls, and
 * that no storage details leak into the DOM.
 */
import { fireEvent, render, screen } from "@testing-library/react";
import userEvent from "@testing-library/user-event";
import { afterEach, beforeEach, describe, expect, it, vi } from "vitest";

import { ModelViewer } from "./model-viewer";

/* ------------------------------------------------------------------ */
/* Minimal three.js fakes                                               */
/* ------------------------------------------------------------------ */

let failLoad = false;

class FakeVector3 {
  x = 0;

  y = 0;

  z = 0;

  constructor(x = 0, y = 0, z = 0) {
    this.x = x;
    this.y = y;
    this.z = z;
  }

  copy(source: FakeVector3): this {
    this.x = source.x;
    this.y = source.y;
    this.z = source.z;
    return this;
  }

  set(x: number, y: number, z: number): this {
    this.x = x;
    this.y = y;
    this.z = z;
    return this;
  }

  clone(): FakeVector3 {
    return new FakeVector3(this.x, this.y, this.z);
  }

  lerp(target: FakeVector3, alpha: number): this {
    this.x += (target.x - this.x) * alpha;
    this.y += (target.y - this.y) * alpha;
    this.z += (target.z - this.z) * alpha;
    return this;
  }

  distanceTo(other: FakeVector3): number {
    const dx = this.x - other.x;
    const dy = this.y - other.y;
    const dz = this.z - other.z;
    return Math.sqrt(dx * dx + dy * dy + dz * dz);
  }
}

class FakeBox3 {
  setFromObject(): this {
    return this;
  }

  getCenter(target: FakeVector3): FakeVector3 {
    return target.set(0, 0, 0);
  }

  getSize(target: FakeVector3): FakeVector3 {
    return target.set(2, 2, 2);
  }
}

class FakeObject3D {
  children: FakeObject3D[] = [];

  visible = true;

  add(child: FakeObject3D): void {
    this.children.push(child);
  }

  remove(child: FakeObject3D): void {
    this.children = this.children.filter((entry) => entry !== child);
  }

  traverse(fn: (object: FakeObject3D) => void): void {
    fn(this);
    for (const child of this.children) {
      child.traverse(fn);
    }
  }
}

class FakeGroup extends FakeObject3D {}

class FakeGeometry {
  points: unknown[] = [];

  setFromPoints(points: unknown[]): void {
    this.points = points;
  }

  dispose(): void {}
}

class FakeLine extends FakeObject3D {
  isLine = true;

  geometry: FakeGeometry;

  material: FakeMaterial;

  constructor(geometry?: FakeGeometry, material?: FakeMaterial) {
    super();
    this.geometry = geometry ?? new FakeGeometry();
    this.material = material ?? new FakeMaterial();
  }
}

class FakeVector2 {
  x = 0;

  y = 0;

  set(x: number, y: number): this {
    this.x = x;
    this.y = y;
    return this;
  }
}

let raycastHits: Array<{ point: FakeVector3 }> = [];

class FakeRaycaster {
  setFromCamera(): void {}

  intersectObjects(): Array<{ point: FakeVector3 }> {
    return raycastHits;
  }
}

class FakeMaterial {
  wireframe = false;

  size = 2;

  constructor(_params?: unknown) {}

  dispose(): void {}
}

class FakeMesh extends FakeObject3D {
  isMesh = true;

  geometry = new FakeGeometry();

  material = new FakeMaterial();
}

class FakePoints extends FakeObject3D {
  isPoints = true;

  geometry = new FakeGeometry();

  material = new FakeMaterial();

  constructor(_geometry?: unknown, _material?: unknown) {
    super();
  }
}

class FakeScene extends FakeObject3D {}

class FakeCamera extends FakeObject3D {
  position = new FakeVector3();

  aspect = 1;

  updateProjectionMatrix(): void {}
}

class FakeLight extends FakeObject3D {
  position = new FakeVector3();
}

class FakeWebGLRenderer {
  domElement: HTMLDivElement;

  constructor() {
    this.domElement = document.createElement("div");
  }

  setPixelRatio(): void {}

  setSize(): void {}

  setClearColor(): void {}

  setAnimationLoop(): void {}

  render(): void {}

  dispose(): void {}
}

class FakeOrbitControls {
  target = new FakeVector3();

  enableDamping = false;

  autoRotate = false;

  constructor(_camera?: unknown, _domElement?: unknown) {}

  addEventListener(): void {}

  listenToKeyEvents(): void {}

  update(): void {}

  dispose(): void {}
}

class FakeGLTFLoader {
  load(
    _url: string,
    onLoad: (gltf: { scene: FakeGroup }) => void,
    _onProgress?: unknown,
    onError?: (error: unknown) => void,
  ): void {
    if (failLoad) {
      onError?.(new Error("GLB load failed"));
      return;
    }
    const scene = new FakeGroup();
    scene.add(new FakeMesh());
    onLoad({ scene });
  }
}

class FakePLYLoader {
  load(
    _url: string,
    onLoad: (geometry: FakeGeometry) => void,
    _onProgress?: unknown,
    onError?: (error: unknown) => void,
  ): void {
    if (failLoad) {
      onError?.(new Error("PLY load failed"));
      return;
    }
    onLoad(new FakeGeometry());
  }
}

vi.mock("three", () => ({
  Box3: FakeBox3,
  BufferGeometry: FakeGeometry,
  DirectionalLight: FakeLight,
  Group: FakeGroup,
  HemisphereLight: FakeLight,
  Line: FakeLine,
  LineBasicMaterial: FakeMaterial,
  LineLoop: FakeLine,
  PerspectiveCamera: FakeCamera,
  Points: FakePoints,
  PointsMaterial: FakeMaterial,
  Raycaster: FakeRaycaster,
  Scene: FakeScene,
  Vector2: FakeVector2,
  Vector3: FakeVector3,
  WebGLRenderer: FakeWebGLRenderer,
}));

vi.mock("three/examples/jsm/controls/OrbitControls.js", () => ({
  OrbitControls: FakeOrbitControls,
}));

vi.mock("three/examples/jsm/loaders/GLTFLoader.js", () => ({
  GLTFLoader: FakeGLTFLoader,
}));

vi.mock("three/examples/jsm/loaders/PLYLoader.js", () => ({
  PLYLoader: FakePLYLoader,
}));

/* ------------------------------------------------------------------ */
/* Fixtures                                                             */
/* ------------------------------------------------------------------ */

const modelPackageId = "11111111-1111-4111-8111-111111111111";

function stubArtifactOk(): void {
  vi.stubGlobal(
    "fetch",
    vi
      .fn()
      .mockResolvedValue(
        new Response(JSON.stringify({ url: "https://cdn.example.test/mesh.glb" }), { status: 200 }),
      ),
  );
}

async function loadAvailableModel(mode: string): Promise<void> {
  stubArtifactOk();
  render(<ModelViewer mode={mode} modelPackageId={modelPackageId} />);
  fireEvent.click(screen.getByRole("button", { name: "Load model" }));
  expect(await screen.findByRole("status")).toHaveTextContent("Model loaded.");
}

beforeEach(() => {
  failLoad = false;
  raycastHits = [];
  // jsdom has no real WebGL: pretend the context exists unless a test says otherwise.
  vi.spyOn(HTMLCanvasElement.prototype, "getContext").mockReturnValue(
    {} as unknown as WebGL2RenderingContext,
  );
});

afterEach(() => {
  vi.unstubAllGlobals();
  vi.restoreAllMocks();
});

const viewerSummary = {
  engineName: "direct-upload-v1",
  engineVersion: "1.0.0",
  geometryRevision: 3,
  modeLabel: "Surface Mesh",
};

describe("model viewer", () => {
  it("provides labelled mesh controls without exposing storage details", () => {
    render(<ModelViewer mode="surface_mesh" modelPackageId={modelPackageId} />);

    expect(screen.getByRole("button", { name: "Load model" })).toBeEnabled();
    expect(screen.getByRole("button", { name: "Front view" })).toBeDisabled();
    expect(screen.getByRole("button", { name: "Wireframe" })).toBeDisabled();
    expect(screen.getByLabelText("surface mesh model viewport")).toBeInTheDocument();
    expect(document.body).not.toHaveTextContent("reconstruction/artifacts");
  });

  it("provides a point-size control for point-cloud modes", () => {
    render(<ModelViewer mode="dense_point_cloud" modelPackageId={modelPackageId} />);

    expect(screen.getByLabelText("Point size")).toBeDisabled();
    expect(screen.queryByRole("button", { name: "Wireframe" })).not.toBeInTheDocument();
  });

  it("keeps unsupported models in a safe non-loading state", () => {
    render(<ModelViewer mode="unknown_model" modelPackageId={modelPackageId} />);

    expect(screen.getByRole("status")).toHaveTextContent("not supported");
    expect(screen.getByRole("button", { name: "Retry" })).toBeDisabled();
  });

  it("reports denied artifact access without disclosing a storage location", async () => {
    vi.stubGlobal(
      "fetch",
      vi
        .fn()
        .mockResolvedValue(
          new Response(JSON.stringify({ error: "MODEL_ACCESS_DENIED" }), { status: 403 }),
        ),
    );
    render(<ModelViewer mode="surface_mesh" modelPackageId={modelPackageId} />);

    fireEvent.click(screen.getByRole("button", { name: "Load model" }));

    expect(await screen.findByRole("status")).toHaveTextContent("not available");
    expect(document.body).not.toHaveTextContent("storage");
  });

  it("loads a surface mesh and enables the camera controls", async () => {
    await loadAvailableModel("surface_mesh");

    // The mocked renderer's canvas is mounted into the viewport.
    expect(screen.getByLabelText("surface mesh model viewport").children.length).toBeGreaterThan(0);
    expect(screen.getByRole("button", { name: "Front view" })).toBeEnabled();
    expect(screen.getByRole("button", { name: "Donor view" })).toBeEnabled();
    expect(screen.getByRole("button", { name: "Reset camera" })).toBeEnabled();
    expect(screen.getByRole("button", { name: "Fit to view" })).toBeEnabled();
    expect(screen.getByRole("button", { name: "Wireframe" })).toBeEnabled();
  });

  it("runs preset views, reset, and fit without crashing the mocked scene", async () => {
    const user = userEvent.setup();
    await loadAvailableModel("surface_mesh");

    await user.click(screen.getByRole("button", { name: "Donor view" }));
    await user.click(screen.getByRole("button", { name: "Top view" }));
    await user.click(screen.getByRole("button", { name: "Reset camera" }));
    await user.click(screen.getByRole("button", { name: "Fit to view" }));
    expect(screen.getByRole("status")).toHaveTextContent("Model loaded.");
  });

  it("toggles wireframe and auto-rotate with pressed state", async () => {
    const user = userEvent.setup();
    await loadAvailableModel("surface_mesh");

    const wireframe = screen.getByRole("button", { name: "Wireframe" });
    const autoRotate = screen.getByRole("button", { name: "Auto-rotate" });
    expect(wireframe).toHaveAttribute("aria-pressed", "false");
    expect(autoRotate).toHaveAttribute("aria-pressed", "false");

    await user.click(wireframe);
    expect(wireframe).toHaveAttribute("aria-pressed", "true");
    await user.click(autoRotate);
    expect(autoRotate).toHaveAttribute("aria-pressed", "true");
  });

  it("loads a point cloud and enables the point-size control", async () => {
    const user = userEvent.setup();
    await loadAvailableModel("dense_point_cloud");

    const pointSize = screen.getByLabelText("Point size");
    expect(pointSize).toBeEnabled();
    expect(screen.queryByRole("button", { name: "Wireframe" })).not.toBeInTheDocument();

    fireEvent.change(pointSize, { target: { value: "6" } });
    expect(pointSize).toHaveValue("6");
    await user.click(screen.getByRole("button", { name: "Front view" }));
    expect(screen.getByRole("status")).toHaveTextContent("Model loaded.");
  });

  it("shows a safe failure state when the artifact cannot be displayed", async () => {
    failLoad = true;
    stubArtifactOk();
    render(<ModelViewer mode="surface_mesh" modelPackageId={modelPackageId} />);

    fireEvent.click(screen.getByRole("button", { name: "Load model" }));

    expect(await screen.findByRole("status")).toHaveTextContent("could not be displayed safely");
    expect(screen.getByRole("button", { name: "Retry" })).toBeEnabled();
  });

  it("declares the no-measurement disclaimer on every render", () => {
    render(<ModelViewer mode="surface_mesh" modelPackageId={modelPackageId} />);

    expect(screen.getByTestId("model-viewer-disclaimer")).toHaveTextContent(
      "does not measure, diagnose, or approve treatment plans",
    );
  });

  it("shows a static summary fallback when WebGL is unavailable", async () => {
    vi.spyOn(HTMLCanvasElement.prototype, "getContext").mockReturnValue(null);
    render(
      <ModelViewer mode="surface_mesh" modelPackageId={modelPackageId} summary={viewerSummary} />,
    );

    fireEvent.click(screen.getByRole("button", { name: "Load model" }));

    expect(await screen.findByRole("status")).toHaveTextContent("does not support WebGL");
    const fallback = screen.getByTestId("model-viewer-static-fallback");
    expect(fallback).toHaveTextContent("Surface Mesh");
    expect(fallback).toHaveTextContent("direct-upload-v1 1.0.0");
    expect(fallback).toHaveTextContent("3");
    // The camera controls stay disabled without a mounted scene.
    expect(screen.getByRole("button", { name: "Front view" })).toBeDisabled();
  });

  it("keeps the static summary visible when the artifact fails to load", async () => {
    failLoad = true;
    stubArtifactOk();
    render(
      <ModelViewer mode="surface_mesh" modelPackageId={modelPackageId} summary={viewerSummary} />,
    );

    fireEvent.click(screen.getByRole("button", { name: "Load model" }));

    expect(await screen.findByRole("status")).toHaveTextContent("could not be displayed safely");
    expect(screen.getByTestId("model-viewer-static-fallback")).toHaveTextContent("Surface Mesh");
  });

  it("is operable by keyboard alone", async () => {
    const user = userEvent.setup();
    render(<ModelViewer mode="surface_mesh" modelPackageId={modelPackageId} />);

    await user.tab();

    expect(screen.getByRole("button", { name: "Load model" })).toHaveFocus();
  });

  it("REGION-002: reports a click on the model as a normalised pick and ignores drags", async () => {
    const onPickPoint = vi.fn();
    raycastHits = [{ point: new FakeVector3(1, 0.5, 0) }];
    stubArtifactOk();
    render(
      <ModelViewer
        mode="surface_mesh"
        modelPackageId={modelPackageId}
        onPickPoint={onPickPoint}
        pickingEnabled
        regionOverlays={[
          {
            id: "r1",
            code: "crown_region",
            points: [
              { id: "p1", order_index: 0, x: 0, y: 0, z: 0 },
              { id: "p2", order_index: 1, x: 1, y: 0, z: 0 },
              { id: "p3", order_index: 2, x: 1, y: 1, z: 0 },
              { id: "p4", order_index: 3, x: 0, y: 1, z: 0 },
            ],
            closed: true,
            hidden: false,
            color: "#7c3aed",
            pattern: "dots",
          },
        ]}
      />,
    );
    fireEvent.click(screen.getByRole("button", { name: "Load model" }));
    expect(await screen.findByRole("status")).toHaveTextContent("Model loaded.");

    const canvas = screen.getByLabelText("surface mesh model viewport").children[0] as HTMLElement;
    vi.spyOn(canvas, "getBoundingClientRect").mockReturnValue({
      x: 0,
      y: 0,
      left: 0,
      top: 0,
      right: 100,
      bottom: 100,
      width: 100,
      height: 100,
      toJSON: () => ({}),
    });

    // Click without drag: the mocked bounding box has centre (0,0,0) and
    // radius 1, so the hit (1, 0.5, 0) normalises to itself.
    fireEvent.pointerDown(canvas, { clientX: 50, clientY: 50 });
    fireEvent.pointerUp(canvas, { clientX: 50, clientY: 50 });
    expect(onPickPoint).toHaveBeenCalledTimes(1);
    expect(onPickPoint).toHaveBeenCalledWith({ x: 1, y: 0.5, z: 0 });

    // A drag (orbit) must not place a point.
    fireEvent.pointerDown(canvas, { clientX: 0, clientY: 0 });
    fireEvent.pointerUp(canvas, { clientX: 50, clientY: 50 });
    expect(onPickPoint).toHaveBeenCalledTimes(1);
  });

  it("REGION-002: does not pick when picking is disabled", async () => {
    const onPickPoint = vi.fn();
    raycastHits = [{ point: new FakeVector3(1, 0, 0) }];
    stubArtifactOk();
    render(
      <ModelViewer mode="surface_mesh" modelPackageId={modelPackageId} onPickPoint={onPickPoint} />,
    );
    fireEvent.click(screen.getByRole("button", { name: "Load model" }));
    expect(await screen.findByRole("status")).toHaveTextContent("Model loaded.");

    const canvas = screen.getByLabelText("surface mesh model viewport").children[0] as HTMLElement;
    vi.spyOn(canvas, "getBoundingClientRect").mockReturnValue({
      x: 0,
      y: 0,
      left: 0,
      top: 0,
      right: 100,
      bottom: 100,
      width: 100,
      height: 100,
      toJSON: () => ({}),
    });
    fireEvent.pointerDown(canvas, { clientX: 50, clientY: 50 });
    fireEvent.pointerUp(canvas, { clientX: 50, clientY: 50 });
    expect(onPickPoint).not.toHaveBeenCalled();
  });
});
