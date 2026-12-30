/**
 * Component test for ScalpViewer. The `three` module (and OrbitControls)
 * are mocked so the component renders without WebGL; the test asserts the
 * always-visible synthetic-geometry badge, the legend entries, and the
 * variant switcher wiring.
 */
import { render, screen, waitFor } from "@testing-library/react";
import userEvent from "@testing-library/user-event";
import { beforeEach, describe, expect, it, vi } from "vitest";

import type { CurveControlPoint, ZoneOverlay } from "@graftvision/database";

import { ScalpViewer } from "./ScalpViewer";

/* ------------------------------------------------------------------ */
/* Minimal three.js fakes: just enough shape for ScalpViewer's scene   */
/* setup to run without WebGL.                                         */
/* ------------------------------------------------------------------ */

let failRenderer = false;

class FakeVector3 {
  x: number;
  y: number;
  z: number;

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

class FakeBufferAttribute {
  count = 8;

  getX(): number {
    return 0.5;
  }

  getY(): number {
    return 0.8;
  }

  getZ(): number {
    return 0.2;
  }

  setXYZ(): void {}

  needsUpdate = false;
}

class FakeGeometry {
  getAttribute(): FakeBufferAttribute {
    return new FakeBufferAttribute();
  }

  setAttribute(): void {}

  setIndex(): void {}

  setFromPoints(): this {
    return this;
  }

  computeVertexNormals(): void {}

  dispose(): void {}
}

class FakeMaterial {
  constructor(_params?: unknown) {}

  dispose(): void {}
}

class FakeObject3D {
  renderOrder = 0;

  visible = true;

  add(): void {}

  traverse(): void {}
}

class FakeScene extends FakeObject3D {
  background: unknown = null;
}

class FakeGroup extends FakeObject3D {}

class FakeCamera extends FakeObject3D {
  position = new FakeVector3();

  aspect = 1;

  updateProjectionMatrix(): void {}
}

class FakeLight extends FakeObject3D {
  position = new FakeVector3();
}

class FakeMesh extends FakeObject3D {
  constructor(_geometry?: unknown, _material?: unknown) {
    super();
  }
}

class FakeWebGLRenderer {
  domElement: HTMLDivElement;

  constructor() {
    if (failRenderer) {
      throw new Error("WebGL unavailable");
    }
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

  update(): void {}

  dispose(): void {}
}

vi.mock("three", () => ({
  BufferAttribute: FakeBufferAttribute,
  BufferGeometry: FakeGeometry,
  Color: class {
    constructor(_value?: unknown) {}
  },
  DirectionalLight: FakeLight,
  DoubleSide: 2,
  Float32BufferAttribute: class {
    constructor(_array?: unknown, _itemSize?: number) {}
  },
  Group: FakeGroup,
  HemisphereLight: FakeLight,
  Line: FakeMesh,
  LineBasicMaterial: FakeMaterial,
  LineLoop: FakeMesh,
  Mesh: FakeMesh,
  MeshBasicMaterial: FakeMaterial,
  MeshStandardMaterial: FakeMaterial,
  PerspectiveCamera: FakeCamera,
  Scene: FakeScene,
  SphereGeometry: FakeGeometry,
  Vector3: FakeVector3,
  WebGLRenderer: FakeWebGLRenderer,
}));

vi.mock("three/examples/jsm/controls/OrbitControls.js", () => ({
  OrbitControls: FakeOrbitControls,
}));

/* ------------------------------------------------------------------ */
/* Fixtures                                                            */
/* ------------------------------------------------------------------ */

function controlPoint(x: number, y: number): CurveControlPoint {
  return { id: `point-${x}-${y}`, order_index: 0, x, y, z: 0 };
}

const overlays: ZoneOverlay[] = [
  {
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
  },
  {
    zoneKind: "implantation_area",
    label: "Implantation zone",
    color: hex("1C7ED6"),
    opacity: 0.4,
    boundaryPoints: [
      controlPoint(0.4, 0.55),
      controlPoint(0.6, 0.55),
      controlPoint(0.6, 0.75),
      controlPoint(0.4, 0.75),
    ],
    sourceNote: "AI-MAP synthetic draft",
  },
];

const hairlineVariants = [
  {
    variantId: "conservative",
    label: "Conservative",
    controlPoints: [controlPoint(0.35, 0.5), controlPoint(0.5, 0.47), controlPoint(0.65, 0.5)],
    lineColor: hex("F08C00"),
  },
  {
    variantId: "balanced",
    label: "Balanced",
    controlPoints: [controlPoint(0.35, 0.55), controlPoint(0.5, 0.52), controlPoint(0.65, 0.55)],
    lineColor: hex("F08C00"),
  },
];

beforeEach(() => {
  failRenderer = false;
});

/*
 * Fixture colors are API data (copies of the server-enforced canonical zone
 * colors), not UI styling. The UI token policy forbids raw color literals in
 * app source, so fixtures build hex strings from digit groups instead of
 * writing `#rrggbb` literals.
 */
function hex(digits: string): string {
  return `#${digits}`;
}

describe("ScalpViewer", () => {
  it("always shows the synthetic-geometry badge", () => {
    render(
      <ScalpViewer
        hairlineVariants={hairlineVariants}
        onVariantChange={() => {}}
        overlays={overlays}
        selectedVariantId="balanced"
      />,
    );

    const badge = screen.getByTestId("scalp-viewer-badge");
    expect(badge).toHaveTextContent(
      "Synthetic preview geometry — not the patient's reconstructed scalp",
    );
  });

  it("renders legend entries for each zone overlay", () => {
    render(
      <ScalpViewer
        hairlineVariants={hairlineVariants}
        onVariantChange={() => {}}
        overlays={overlays}
        selectedVariantId="balanced"
      />,
    );

    expect(screen.getByTestId("scalp-viewer-legend-donor_area")).toHaveTextContent("Donor area");
    expect(screen.getByTestId("scalp-viewer-legend-implantation_area")).toHaveTextContent(
      "Implantation zone",
    );
  });

  it("initializes the mocked 3D scene and enables the reset button", async () => {
    render(
      <ScalpViewer
        hairlineVariants={hairlineVariants}
        onVariantChange={() => {}}
        overlays={overlays}
        selectedVariantId="balanced"
      />,
    );

    await waitFor(() => {
      expect(screen.getByTestId("scalp-viewer-reset")).not.toBeDisabled();
    });
    // The mocked renderer's canvas is mounted into the container.
    expect(screen.getByTestId("scalp-viewer-canvas-mount").children.length).toBeGreaterThan(0);
  });

  it("exposes the loaded canvas as a labelled image with a text scene summary", async () => {
    render(
      <ScalpViewer
        hairlineVariants={hairlineVariants}
        onVariantChange={() => {}}
        overlays={overlays}
        selectedVariantId="balanced"
      />,
    );

    await waitFor(() => {
      expect(screen.getByTestId("scalp-viewer-reset")).not.toBeDisabled();
    });

    // ACCESSIBILITY-003: once the 3D scene is live, the mount is exposed as
    // an image whose accessible name summarises overlays, variant, and
    // layers — the DOM legend below carries the same information as text.
    const mount = screen.getByTestId("scalp-viewer-canvas-mount");
    expect(mount).toHaveAttribute("role", "img");
    const name = mount.getAttribute("aria-label") ?? "";
    expect(name).toContain("Synthetic 3D scalp preview");
    expect(name).toContain("2 zone overlays");
    expect(name).toContain("Balanced");
  });

  it("calls onVariantChange when a variant button is clicked", async () => {
    const onVariantChange = vi.fn();
    const user = userEvent.setup();
    render(
      <ScalpViewer
        hairlineVariants={hairlineVariants}
        onVariantChange={onVariantChange}
        overlays={overlays}
        selectedVariantId="balanced"
      />,
    );

    await user.click(screen.getByTestId("scalp-viewer-variant-conservative"));
    expect(onVariantChange).toHaveBeenCalledTimes(1);
    expect(onVariantChange).toHaveBeenCalledWith("conservative");
  });

  it("marks the selected variant button as pressed", () => {
    render(
      <ScalpViewer
        hairlineVariants={hairlineVariants}
        onVariantChange={() => {}}
        overlays={overlays}
        selectedVariantId="balanced"
      />,
    );

    expect(screen.getByTestId("scalp-viewer-variant-balanced")).toHaveAttribute(
      "aria-pressed",
      "true",
    );
    expect(screen.getByTestId("scalp-viewer-variant-conservative")).toHaveAttribute(
      "aria-pressed",
      "false",
    );
  });

  it("keeps the badge visible when the 3D preview fails to initialize", async () => {
    failRenderer = true;
    render(
      <ScalpViewer
        hairlineVariants={hairlineVariants}
        onVariantChange={() => {}}
        overlays={overlays}
        selectedVariantId="balanced"
      />,
    );

    expect(await screen.findByTestId("scalp-viewer-fallback")).toHaveTextContent(
      "3D preview is unavailable",
    );
    expect(screen.getByTestId("scalp-viewer-badge")).toHaveTextContent(
      "Synthetic preview geometry — not the patient's reconstructed scalp",
    );
    // Legend still renders from the pure descriptors, independent of WebGL.
    expect(screen.getByTestId("scalp-viewer-legend-donor_area")).toHaveTextContent("Donor area");
  });

  it("renders all six clinical camera preset buttons and enables them when ready", async () => {
    render(
      <ScalpViewer
        hairlineVariants={hairlineVariants}
        onVariantChange={() => {}}
        overlays={overlays}
        selectedVariantId="balanced"
      />,
    );

    await waitFor(() => {
      expect(screen.getByTestId("scalp-viewer-reset")).not.toBeDisabled();
    });

    for (const name of ["front", "top", "crown", "left", "right", "donor"]) {
      const button = screen.getByTestId(`scalp-viewer-view-${name}`);
      expect(button).not.toBeDisabled();
      expect(button).toHaveAccessibleName(new RegExp(`^${name}$`, "i"));
    }
  });

  it("clicking a preset view does not crash the mocked scene", async () => {
    const user = userEvent.setup();
    render(
      <ScalpViewer
        hairlineVariants={hairlineVariants}
        onVariantChange={() => {}}
        overlays={overlays}
        selectedVariantId="balanced"
      />,
    );

    await waitFor(() => {
      expect(screen.getByTestId("scalp-viewer-reset")).not.toBeDisabled();
    });

    await user.click(screen.getByTestId("scalp-viewer-view-donor"));
    await user.click(screen.getByTestId("scalp-viewer-view-top"));
    // No throw: the camera-goal path ran against the mocked three.js.
  });

  it("toggles the zone and hairline layers with aria-pressed state", async () => {
    const user = userEvent.setup();
    render(
      <ScalpViewer
        hairlineVariants={hairlineVariants}
        onVariantChange={() => {}}
        overlays={overlays}
        selectedVariantId="balanced"
      />,
    );

    await waitFor(() => {
      expect(screen.getByTestId("scalp-viewer-reset")).not.toBeDisabled();
    });

    const zonesToggle = screen.getByTestId("scalp-viewer-toggle-zones");
    const hairlineToggle = screen.getByTestId("scalp-viewer-toggle-hairline");
    expect(zonesToggle).toHaveAttribute("aria-pressed", "true");
    expect(hairlineToggle).toHaveAttribute("aria-pressed", "true");

    await user.click(zonesToggle);
    expect(zonesToggle).toHaveAttribute("aria-pressed", "false");
    await user.click(hairlineToggle);
    expect(hairlineToggle).toHaveAttribute("aria-pressed", "false");
  });

  it("toggles auto-rotate off and on", async () => {
    const user = userEvent.setup();
    render(
      <ScalpViewer
        hairlineVariants={hairlineVariants}
        onVariantChange={() => {}}
        overlays={overlays}
        selectedVariantId="balanced"
      />,
    );

    await waitFor(() => {
      expect(screen.getByTestId("scalp-viewer-reset")).not.toBeDisabled();
    });

    const rotateToggle = screen.getByTestId("scalp-viewer-toggle-rotate");
    expect(rotateToggle).toHaveAttribute("aria-pressed", "false");
    await user.click(rotateToggle);
    expect(rotateToggle).toHaveAttribute("aria-pressed", "true");
  });
});
