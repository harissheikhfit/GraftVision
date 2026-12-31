import { describe, expect, it } from "vitest";

import {
  analyzePixels,
  framingCoverage,
  laplacianVariance,
  meanBrightness,
  precheckMetrics,
  readJpegOrientation,
  type ScanPixelData,
} from "./scan-image-metrics";

function makePixels(
  width: number,
  height: number,
  fill: (x: number, y: number) => readonly [number, number, number],
): ScanPixelData {
  const data = new Uint8ClampedArray(width * height * 4);
  for (let y = 0; y < height; y += 1) {
    for (let x = 0; x < width; x += 1) {
      const [r, g, b] = fill(x, y);
      const i = (y * width + x) * 4;
      data[i] = r;
      data[i + 1] = g;
      data[i + 2] = b;
      data[i + 3] = 255;
    }
  }
  return { data, height, width };
}

describe("meanBrightness", () => {
  it("reports near 255 for white and near 0 for black", () => {
    const white = makePixels(8, 8, () => [255, 255, 255]);
    const black = makePixels(8, 8, () => [0, 0, 0]);
    expect(meanBrightness(white)).toBeCloseTo(255, 0);
    expect(meanBrightness(black)).toBeCloseTo(0, 0);
  });

  it("reports mid grey around 128", () => {
    const grey = makePixels(8, 8, () => [128, 128, 128]);
    expect(meanBrightness(grey)).toBeCloseTo(128, 0);
  });
});

describe("laplacianVariance", () => {
  it("is near zero for a flat image", () => {
    const flat = makePixels(16, 16, () => [128, 128, 128]);
    expect(laplacianVariance(flat)).toBeLessThan(1);
  });

  it("is high for a sharp checkerboard", () => {
    const sharp = makePixels(32, 32, (x, y) =>
      (Math.floor(x / 2) + Math.floor(y / 2)) % 2 === 0 ? [0, 0, 0] : [255, 255, 255],
    );
    expect(laplacianVariance(sharp)).toBeGreaterThan(80);
  });

  it("returns 0 for degenerate sizes", () => {
    const tiny = makePixels(2, 2, () => [10, 10, 10]);
    expect(laplacianVariance(tiny)).toBe(0);
  });
});

describe("framingCoverage", () => {
  it("measures a centred subject box", () => {
    const framed = makePixels(100, 100, (x, y) =>
      x >= 25 && x < 75 && y >= 25 && y < 75 ? [20, 20, 20] : [240, 240, 240],
    );
    const coverage = framingCoverage(framed);
    expect(coverage).toBeGreaterThan(0.2);
    expect(coverage).toBeLessThan(0.35);
  });

  it("stays within 0..1", () => {
    const noise = makePixels(24, 24, (x, y) => [x * 10, y * 10, 128] as const);
    const coverage = framingCoverage(noise);
    expect(coverage).toBeGreaterThanOrEqual(0);
    expect(coverage).toBeLessThanOrEqual(1);
  });
});

describe("analyzePixels", () => {
  it("combines the three metrics with dimensions", () => {
    const pixels = makePixels(64, 48, () => [200, 200, 200]);
    const metrics = analyzePixels(pixels);
    expect(metrics.width).toBe(64);
    expect(metrics.height).toBe(48);
    expect(metrics.brightness).toBeCloseTo(200, 0);
    expect(metrics.blurVariance).toBeLessThan(1);
  });
});

describe("precheckMetrics", () => {
  const good = {
    blurVariance: 400,
    brightness: 120,
    framingCoverage: 0.5,
    height: 1600,
    width: 1200,
  };

  it("passes a good capture", () => {
    expect(precheckMetrics(good)).toEqual({ ok: true, reasonCode: null });
  });

  it("rejects small images", () => {
    expect(precheckMetrics({ ...good, width: 800 }).reasonCode).toBe("IMAGE_TOO_SMALL");
  });

  it("rejects blurry images", () => {
    expect(precheckMetrics({ ...good, blurVariance: 12 }).reasonCode).toBe("IMAGE_TOO_BLURRY");
  });

  it("rejects dark and bright images", () => {
    expect(precheckMetrics({ ...good, brightness: 20 }).reasonCode).toBe("IMAGE_TOO_DARK");
    expect(precheckMetrics({ ...good, brightness: 230 }).reasonCode).toBe("IMAGE_TOO_BRIGHT");
  });

  it("flags bad framing", () => {
    expect(precheckMetrics({ ...good, framingCoverage: 0.02 }).reasonCode).toBe("SUBJECT_TOO_FAR");
    expect(precheckMetrics({ ...good, framingCoverage: 0.99 }).reasonCode).toBe(
      "SUBJECT_TOO_CLOSE",
    );
  });
});

describe("readJpegOrientation", () => {
  it("parses EXIF orientation 6 from a minimal JPEG", () => {
    const bytes = new Uint8Array([
      0xff, 0xd8, 0xff, 0xe1, 0x00, 0x22, 0x45, 0x78, 0x69, 0x66, 0x00, 0x00, 0x49, 0x49, 0x2a,
      0x00, 0x08, 0x00, 0x00, 0x00, 0x01, 0x00, 0x12, 0x01, 0x03, 0x00, 0x01, 0x00, 0x00, 0x00,
      0x06, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0xff, 0xda,
    ]);
    expect(readJpegOrientation(bytes)).toBe(6);
  });

  it("returns 1 for non-JPEG bytes", () => {
    expect(readJpegOrientation(new Uint8Array([0x89, 0x50, 0x4e, 0x47]))).toBe(1);
    expect(readJpegOrientation(new Uint8Array([]))).toBe(1);
  });

  it("returns 1 for a JPEG without EXIF", () => {
    expect(readJpegOrientation(new Uint8Array([0xff, 0xd8, 0xff, 0xda]))).toBe(1);
  });
});
