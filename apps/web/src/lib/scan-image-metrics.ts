/**
 * Client-side technical image metrics for guided scan capture.
 *
 * Deterministic heuristics only (no ML, no AI): blur via Laplacian variance,
 * brightness via mean luminance, framing via a subject/background bounding-box
 * estimate, and EXIF orientation parsing for JPEG uploads.
 *
 * These metrics exist so the assistant sees a problem BEFORE uploading. The
 * authoritative pass / retake decision is made server-side by
 * `graftvision_private.assess_scan_technical_metrics`, which applies the same
 * thresholds (blur < 80, brightness < 45 or > 210, framing < 0.08 or > 0.92,
 * minimum dimension 1024, orientation 1). The client pre-check mirrors those
 * thresholds so the guidance matches the verdict the doctor will see.
 */

export interface ScanPixelData {
  readonly data: Uint8ClampedArray;
  readonly height: number;
  readonly width: number;
}

export interface ScanImageMetrics {
  /** Mean luminance on the 0-255 scale used by the server validator. */
  readonly brightness: number;
  /** Laplacian variance; higher means sharper. Server retakes below 80. */
  readonly blurVariance: number;
  /** Estimated subject bounding-box area as a fraction of the frame, 0..1. */
  readonly framingCoverage: number;
  readonly height: number;
  readonly width: number;
}

function luminanceAt(data: Uint8ClampedArray, index: number): number {
  const r = data[index] ?? 0;
  const g = data[index + 1] ?? 0;
  const b = data[index + 2] ?? 0;
  return 0.299 * r + 0.587 * g + 0.114 * b;
}

/** Mean luminance (0-255). */
export function meanBrightness(pixels: ScanPixelData): number {
  const { data, width, height } = pixels;
  const count = width * height;
  if (count < 1) return 0;
  let sum = 0;
  for (let i = 0; i < count; i += 1) {
    sum += luminanceAt(data, i * 4);
  }
  return sum / count;
}

/**
 * Variance of the Laplacian response over the luminance channel.
 * Sharp natural images score in the hundreds; a flat or heavily blurred
 * image scores near zero.
 */
export function laplacianVariance(pixels: ScanPixelData): number {
  const { data, width, height } = pixels;
  if (width < 3 || height < 3) return 0;
  const gray = new Float64Array(width * height);
  for (let i = 0; i < width * height; i += 1) {
    gray[i] = luminanceAt(data, i * 4);
  }
  let sum = 0;
  let sumSquares = 0;
  let count = 0;
  for (let y = 1; y < height - 1; y += 1) {
    for (let x = 1; x < width - 1; x += 1) {
      const center = gray[y * width + x] ?? 0;
      const response =
        (gray[(y - 1) * width + x] ?? 0) +
        (gray[(y + 1) * width + x] ?? 0) +
        (gray[y * width + (x - 1)] ?? 0) +
        (gray[y * width + (x + 1)] ?? 0) -
        4 * center;
      sum += response;
      sumSquares += response * response;
      count += 1;
    }
  }
  if (count < 1) return 0;
  const mean = sum / count;
  return Math.max(0, sumSquares / count - mean * mean);
}

function colorDistance(
  data: Uint8ClampedArray,
  index: number,
  r: number,
  g: number,
  b: number,
): number {
  const dr = (data[index] ?? 0) - r;
  const dg = (data[index + 1] ?? 0) - g;
  const db = (data[index + 2] ?? 0) - b;
  return Math.sqrt(dr * dr + dg * dg + db * db);
}

/**
 * Heuristic subject framing: the background colour is estimated from the
 * image border, then the bounding box of pixels that differ strongly from
 * the background is measured against the full frame. Works for head photos
 * against a reasonably plain backdrop; reported as 0..1.
 */
export function framingCoverage(pixels: ScanPixelData): number {
  const { data, width, height } = pixels;
  if (width < 1 || height < 1) return 0;
  const borderSamples: Array<readonly [number, number, number]> = [];
  const stepX = Math.max(1, Math.floor(width / 32));
  const stepY = Math.max(1, Math.floor(height / 32));
  for (let x = 0; x < width; x += stepX) {
    const top = x * 4;
    const bottom = ((height - 1) * width + x) * 4;
    borderSamples.push([data[top] ?? 0, data[top + 1] ?? 0, data[top + 2] ?? 0]);
    borderSamples.push([data[bottom] ?? 0, data[bottom + 1] ?? 0, data[bottom + 2] ?? 0]);
  }
  for (let y = 0; y < height; y += stepY) {
    const left = y * width * 4;
    const right = (y * width + (width - 1)) * 4;
    borderSamples.push([data[left] ?? 0, data[left + 1] ?? 0, data[left + 2] ?? 0]);
    borderSamples.push([data[right] ?? 0, data[right + 1] ?? 0, data[right + 2] ?? 0]);
  }
  const median = (values: number[]): number => {
    const sorted = [...values].sort((a, b) => a - b);
    return sorted[Math.floor(sorted.length / 2)] ?? 0;
  };
  const bgR = median(borderSamples.map((s) => s[0]));
  const bgG = median(borderSamples.map((s) => s[1]));
  const bgB = median(borderSamples.map((s) => s[2]));

  let minX = width;
  let minY = height;
  let maxX = -1;
  let maxY = -1;
  const sampleStep = Math.max(1, Math.floor(Math.min(width, height) / 160));
  for (let y = 0; y < height; y += sampleStep) {
    for (let x = 0; x < width; x += sampleStep) {
      const index = (y * width + x) * 4;
      if (colorDistance(data, index, bgR, bgG, bgB) > 48) {
        if (x < minX) minX = x;
        if (y < minY) minY = y;
        if (x > maxX) maxX = x;
        if (y > maxY) maxY = y;
      }
    }
  }
  if (maxX < minX || maxY < minY) return 1;
  const boxArea = (maxX - minX + 1) * (maxY - minY + 1);
  const frameArea = width * height;
  return Math.min(1, Math.max(0, boxArea / frameArea));
}

export function analyzePixels(pixels: ScanPixelData): ScanImageMetrics {
  return {
    blurVariance: laplacianVariance(pixels),
    brightness: meanBrightness(pixels),
    framingCoverage: framingCoverage(pixels),
    height: pixels.height,
    width: pixels.width,
  };
}

/** Mirror of the server validator thresholds, for pre-upload guidance. */
export function precheckMetrics(metrics: ScanImageMetrics): {
  readonly ok: boolean;
  readonly reasonCode: string | null;
} {
  if (metrics.width < 1024 || metrics.height < 1024)
    return { ok: false, reasonCode: "IMAGE_TOO_SMALL" };
  if (metrics.blurVariance < 80) return { ok: false, reasonCode: "IMAGE_TOO_BLURRY" };
  if (metrics.brightness < 45) return { ok: false, reasonCode: "IMAGE_TOO_DARK" };
  if (metrics.brightness > 210) return { ok: false, reasonCode: "IMAGE_TOO_BRIGHT" };
  if (metrics.framingCoverage < 0.08) return { ok: false, reasonCode: "SUBJECT_TOO_FAR" };
  if (metrics.framingCoverage > 0.92) return { ok: false, reasonCode: "SUBJECT_TOO_CLOSE" };
  return { ok: true, reasonCode: null };
}

/**
 * Parse the EXIF orientation tag (1-8) from JPEG bytes. Returns 1 when the
 * file is not a JPEG or carries no orientation tag.
 */
export function readJpegOrientation(bytes: Uint8Array): number {
  if (bytes.length < 4 || bytes[0] !== 0xff || bytes[1] !== 0xd8) return 1;
  let offset = 2;
  while (offset + 9 < bytes.length) {
    if (bytes[offset] !== 0xff) return 1;
    const marker = bytes[offset + 1] ?? 0;
    const length = ((bytes[offset + 2] ?? 0) << 8) | (bytes[offset + 3] ?? 0);
    if (length < 2) return 1;
    if (marker === 0xe1 && length >= 10) {
      const header = String.fromCharCode(
        bytes[offset + 4] ?? 0,
        bytes[offset + 5] ?? 0,
        bytes[offset + 6] ?? 0,
        bytes[offset + 7] ?? 0,
      );
      if (header === "Exif") {
        const tiffStart = offset + 10;
        const littleEndian = bytes[tiffStart] === 0x49 && bytes[tiffStart + 1] === 0x49;
        const view = new DataView(bytes.buffer, bytes.byteOffset, bytes.byteLength);
        const readU16 = (at: number): number =>
          littleEndian ? view.getUint16(at, true) : view.getUint16(at, false);
        const readU32 = (at: number): number =>
          littleEndian ? view.getUint32(at, true) : view.getUint32(at, false);
        const ifdOffset = tiffStart + readU32(tiffStart + 4);
        const entries = readU16(ifdOffset);
        for (let i = 0; i < entries; i += 1) {
          const entry = ifdOffset + 2 + i * 12;
          if (readU16(entry) === 0x0112) {
            const orientation = readU16(entry + 8);
            if (orientation >= 1 && orientation <= 8) return orientation;
            return 1;
          }
        }
        return 1;
      }
    }
    if (marker === 0xda || marker === 0xd9) break;
    offset += length + 2;
  }
  return 1;
}

const PRECHECK_REASON_LABELS: Record<string, string> = {
  IMAGE_TOO_BLURRY: "Too blurry — hold the phone steady and retake.",
  IMAGE_TOO_BRIGHT: "Too bright — move away from direct light and retake.",
  IMAGE_TOO_DARK: "Too dark — add light on the scalp and retake.",
  IMAGE_TOO_SMALL: "Resolution too low — move closer or use the rear camera.",
  SUBJECT_TOO_CLOSE: "Head fills the frame — step back a little.",
  SUBJECT_TOO_FAR: "Head is small in the frame — move closer.",
};

export function precheckReasonLabel(reasonCode: string | null): string {
  if (!reasonCode) return "Looks good — ready to upload.";
  return PRECHECK_REASON_LABELS[reasonCode] ?? "Quality issue — retake this angle.";
}
