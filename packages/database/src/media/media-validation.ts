import "server-only";

/**
 * MEDIA-002 — Dependency-free clinical image probing for the finalisation pipeline.
 *
 * These pure helpers detect an image's true format from its magic bytes and read
 * its dimensions without any native image library. They are the single source of
 * truth shared by the scan upload route and the scan capture server action, so the
 * pre-upload signature gate and the post-upload finalisation probe cannot drift.
 *
 * Clinical safety: probing is provisional file-hygiene only. It never diagnoses,
 * scores quality, or interprets clinical content — it only answers "is this byte
 * stream what the uploader claims it is?".
 */

export type SupportedClinicalImageMime = "image/jpeg" | "image/png" | "image/webp";

export const SUPPORTED_CLINICAL_IMAGE_MIMES: readonly SupportedClinicalImageMime[] = [
  "image/jpeg",
  "image/png",
  "image/webp",
];

/** Storage bucket cap for clinical images; finalisation re-checks it server-side. */
export const CLINICAL_IMAGE_MAX_BYTE_SIZE = 10_485_760;
/** Sanity bounds for probed dimensions; absurd values indicate malformed streams. */
export const CLINICAL_IMAGE_MIN_DIMENSION_PX = 32;
export const CLINICAL_IMAGE_MAX_DIMENSION_PX = 12_000;
/** EXIF orientation codes the pipeline accepts (1 = normal, 3/6/8 = rotated). */
export const VALID_EXIF_ORIENTATION_CODES = [1, 3, 6, 8] as const;
export type ExifOrientationCode = (typeof VALID_EXIF_ORIENTATION_CODES)[number];

export interface MediaByteProbe {
  readonly declaredMime: SupportedClinicalImageMime;
  /** MIME detected from magic bytes, or null when the stream is not a supported image. */
  readonly detectedMime: SupportedClinicalImageMime | null;
  readonly signatureOk: boolean;
  readonly width: number | null;
  readonly height: number | null;
  /** Machine-readable reason when the probe fails, null on success. */
  readonly malformedReason:
    "unsupported_mime" | "signature_mismatch" | "truncated_stream" | "invalid_dimensions" | null;
}

function isSupportedMime(value: string): value is SupportedClinicalImageMime {
  return (SUPPORTED_CLINICAL_IMAGE_MIMES as readonly string[]).includes(value);
}

/** Detects the true image MIME from magic bytes; null for unrecognised streams. */
export function detectImageMime(bytes: Uint8Array): SupportedClinicalImageMime | null {
  if (bytes.length < 12) return null;
  if (bytes[0] === 0xff && bytes[1] === 0xd8) return "image/jpeg";
  if (
    bytes[0] === 0x89 &&
    bytes[1] === 0x50 &&
    bytes[2] === 0x4e &&
    bytes[3] === 0x47 &&
    bytes[4] === 0x0d &&
    bytes[5] === 0x0a &&
    bytes[6] === 0x1a &&
    bytes[7] === 0x0a
  )
    return "image/png";
  const riff = String.fromCharCode(bytes[0] ?? 0, bytes[1] ?? 0, bytes[2] ?? 0, bytes[3] ?? 0);
  const webp = String.fromCharCode(bytes[8] ?? 0, bytes[9] ?? 0, bytes[10] ?? 0, bytes[11] ?? 0);
  if (riff === "RIFF" && webp === "WEBP") return "image/webp";
  return null;
}

/** Back-compatible signature check kept for the pre-upload gates in apps/web. */
export function hasValidSignature(bytes: Uint8Array, type: string): boolean {
  return detectImageMime(bytes) === type;
}

function readJpegDimensions(bytes: Uint8Array): { height: number; width: number } | null {
  // SOI must be followed by marker segments; SOF0–SOF3 carry dimensions.
  for (let offset = 2; offset + 9 < bytes.length;) {
    if (bytes[offset] !== 0xff) return null;
    const marker = bytes[offset + 1] ?? 0;
    if (marker === 0x01 || (marker >= 0xd0 && marker <= 0xd9)) {
      offset += 2;
      continue;
    }
    const length = ((bytes[offset + 2] ?? 0) << 8) | (bytes[offset + 3] ?? 0);
    if (length < 2) return null;
    if (marker >= 0xc0 && marker <= 0xc3 && offset + 9 <= bytes.length) {
      return {
        height: ((bytes[offset + 5] ?? 0) << 8) | (bytes[offset + 6] ?? 0),
        width: ((bytes[offset + 7] ?? 0) << 8) | (bytes[offset + 8] ?? 0),
      };
    }
    if (offset + length + 2 > bytes.length) return null;
    offset += length + 2;
  }
  return null;
}

function readPngDimensions(bytes: Uint8Array): { height: number; width: number } | null {
  // 8-byte signature + 4-byte length + "IHDR" + width/height at offsets 16/20.
  if (bytes.length < 24) return null;
  const view = new DataView(bytes.buffer, bytes.byteOffset, bytes.byteLength);
  const ihdr =
    String.fromCharCode(bytes[12] ?? 0, bytes[13] ?? 0, bytes[14] ?? 0, bytes[15] ?? 0) === "IHDR";
  if (!ihdr) return null;
  return { height: view.getUint32(20), width: view.getUint32(16) };
}

function readWebpDimensions(bytes: Uint8Array): { height: number; width: number } | null {
  if (bytes.length < 30) return null;
  const chunk = String.fromCharCode(bytes[12] ?? 0, bytes[13] ?? 0, bytes[14] ?? 0, bytes[15] ?? 0);
  if (chunk === "VP8X") {
    // Extended format: 24-bit canvas width/height minus one at offsets 21/24.
    return {
      height: 1 + (bytes[24] ?? 0) + ((bytes[25] ?? 0) << 8) + ((bytes[26] ?? 0) << 16),
      width: 1 + (bytes[21] ?? 0) + ((bytes[22] ?? 0) << 8) + ((bytes[23] ?? 0) << 16),
    };
  }
  if (chunk === "VP8 ") {
    // Lossy: 0x9d 0x01 0x2a start code, then 14-bit width/height.
    const start = 20;
    if (
      bytes.length >= start + 10 &&
      bytes[start + 3] === 0x9d &&
      bytes[start + 4] === 0x01 &&
      bytes[start + 5] === 0x2a
    ) {
      const width = (bytes[start + 6] ?? 0) | (((bytes[start + 7] ?? 0) & 0x3f) << 8);
      const height = (bytes[start + 8] ?? 0) | (((bytes[start + 9] ?? 0) & 0x3f) << 8);
      return { height, width };
    }
    return null;
  }
  if (chunk === "VP8L") {
    // Lossless: 0x2f signature byte, then packed 14-bit (width-1),(height-1).
    const start = 21;
    if (bytes.length >= start + 4 && bytes[start] === 0x2f) {
      const b1 = bytes[start + 1] ?? 0;
      const b2 = bytes[start + 2] ?? 0;
      const b3 = bytes[start + 3] ?? 0;
      const b4 = bytes[start + 4] ?? 0;
      return {
        height: 1 + (((b4 & 0x0f) << 10) | (b3 << 2) | ((b2 & 0xc0) >> 6)),
        width: 1 + (((b2 & 0x3f) << 8) | b1),
      };
    }
    return null;
  }
  return null;
}

/** Reads image dimensions from a probed stream; null when unreadable. */
export function readImageDimensions(bytes: Uint8Array): { height: number; width: number } | null {
  const detected = detectImageMime(bytes);
  if (detected === "image/jpeg") return readJpegDimensions(bytes);
  if (detected === "image/png") return readPngDimensions(bytes);
  if (detected === "image/webp") return readWebpDimensions(bytes);
  return null;
}

function dimensionsSane(width: number, height: number): boolean {
  return (
    Number.isInteger(width) &&
    Number.isInteger(height) &&
    width >= CLINICAL_IMAGE_MIN_DIMENSION_PX &&
    height >= CLINICAL_IMAGE_MIN_DIMENSION_PX &&
    width <= CLINICAL_IMAGE_MAX_DIMENSION_PX &&
    height <= CLINICAL_IMAGE_MAX_DIMENSION_PX
  );
}

/**
 * Probes an uploaded byte stream against the uploader's declared MIME.
 * Every failure path yields a machine-readable reason for quarantine/reject.
 */
export function probeMediaBytes(bytes: Uint8Array, declaredMime: string): MediaByteProbe {
  if (!isSupportedMime(declaredMime)) {
    return {
      declaredMime: "image/jpeg",
      detectedMime: null,
      height: null,
      malformedReason: "unsupported_mime",
      signatureOk: false,
      width: null,
    };
  }
  const detectedMime = detectImageMime(bytes);
  if (!detectedMime) {
    return {
      declaredMime,
      detectedMime: null,
      height: null,
      malformedReason: "signature_mismatch",
      signatureOk: false,
      width: null,
    };
  }
  if (detectedMime !== declaredMime) {
    return {
      declaredMime,
      detectedMime,
      height: null,
      malformedReason: "signature_mismatch",
      signatureOk: false,
      width: null,
    };
  }
  const dimensions = readImageDimensions(bytes);
  if (!dimensions) {
    return {
      declaredMime,
      detectedMime,
      height: null,
      malformedReason: "truncated_stream",
      signatureOk: true,
      width: null,
    };
  }
  if (!dimensionsSane(dimensions.width, dimensions.height)) {
    return {
      declaredMime,
      detectedMime,
      height: dimensions.height,
      malformedReason: "invalid_dimensions",
      signatureOk: true,
      width: dimensions.width,
    };
  }
  return {
    declaredMime,
    detectedMime,
    height: dimensions.height,
    malformedReason: null,
    signatureOk: true,
    width: dimensions.width,
  };
}

export interface PrivacyStripResult {
  /** Sanitised bytes: privacy segments removed, image data untouched. */
  readonly bytes: Uint8Array;
  /** True when at least one privacy segment was removed. */
  readonly stripped: boolean;
  /** EXIF orientation found in the original stream (null when absent). */
  readonly exifOrientation: number | null;
}

function ascii(bytes: Uint8Array, offset: number, length: number): string {
  let out = "";
  for (let i = 0; i < length; i++) out += String.fromCharCode(bytes[offset + i] ?? 0);
  return out;
}

/** Reads the EXIF orientation tag from an APP1 Exif payload; null when absent/unparseable. */
function readExifOrientation(payload: Uint8Array): number | null {
  // Payload starts with "Exif\0\0", then a TIFF header.
  if (payload.length < 14 || ascii(payload, 0, 6) !== "Exif\0\0") return null;
  const little = payload[6] === 0x49 && payload[7] === 0x49;
  const big = payload[6] === 0x4d && payload[7] === 0x4d;
  if (!little && !big) return null;
  const view = new DataView(payload.buffer, payload.byteOffset, payload.byteLength);
  const u16 = (off: number) => (little ? view.getUint16(off, true) : view.getUint16(off, false));
  const u32 = (off: number) => (little ? view.getUint32(off, true) : view.getUint32(off, false));
  if (u16(8) !== 0x2a) return null;
  const ifdOffset = 6 + u32(10);
  if (ifdOffset + 2 > payload.length) return null;
  const entries = u16(ifdOffset);
  for (let i = 0; i < entries; i++) {
    const entry = ifdOffset + 2 + i * 12;
    if (entry + 12 > payload.length) return null;
    if (u16(entry) === 0x0112 && u16(entry + 2) === 3 && u32(entry + 4) === 1) {
      const value = little ? view.getUint16(entry + 8, true) : view.getUint16(entry + 8, false);
      return (VALID_EXIF_ORIENTATION_CODES as readonly number[]).includes(value) ? value : null;
    }
  }
  return null;
}

/** Builds a minimal EXIF payload carrying only the orientation tag (32 bytes). */
function buildMinimalExifPayload(orientation: number): Uint8Array {
  const payload = new Uint8Array(32);
  const text = new TextEncoder();
  payload.set(text.encode("Exif\0\0"), 0);
  payload.set([0x49, 0x49, 0x2a, 0x00, 0x08, 0x00, 0x00, 0x00], 6); // II*\0, IFD at 8
  payload.set([0x01, 0x00], 14); // one entry
  payload.set([0x12, 0x01, 0x03, 0x00, 0x01, 0x00, 0x00, 0x00], 16); // tag 0x0112, SHORT, count 1
  payload[24] = orientation & 0xff;
  payload[25] = (orientation >> 8) & 0xff;
  // bytes 26..31 remain zero: value padding + next-IFD offset
  return payload;
}

function stripJpegPrivacy(bytes: Uint8Array): PrivacyStripResult {
  const out: number[] = [0xff, 0xd8];
  let stripped = false;
  let exifOrientation: number | null = null;
  let offset = 2;
  while (offset + 1 < bytes.length) {
    if (bytes[offset] !== 0xff) break; // corrupt; probe will reject downstream
    const marker = bytes[offset + 1] ?? 0;
    if (marker === 0xd9) {
      out.push(0xff, 0xd9);
      offset += 2;
      break;
    }
    if (marker === 0x01 || (marker >= 0xd0 && marker <= 0xd8)) {
      out.push(0xff, marker);
      offset += 2;
      continue;
    }
    if (offset + 3 >= bytes.length) break;
    const length = ((bytes[offset + 2] ?? 0) << 8) | (bytes[offset + 3] ?? 0);
    if (length < 2 || offset + 2 + length > bytes.length) break;
    const payload = bytes.subarray(offset + 4, offset + 2 + length);
    if (marker === 0xe1 || marker === 0xed) {
      // APP1 (Exif/XMP) and APP13 (Photoshop/IPTC): privacy segments, dropped.
      stripped = true;
      if (marker === 0xe1) {
        const orientation = readExifOrientation(payload);
        if (orientation !== null) exifOrientation = orientation;
      }
      offset += 2 + length;
      continue;
    }
    if (marker === 0xda) {
      // SOS: entropy-coded data follows to EOF; copy verbatim.
      for (let i = offset; i < bytes.length; i++) out.push(bytes[i] ?? 0);
      offset = bytes.length;
      break;
    }
    for (let i = offset; i < offset + 2 + length; i++) out.push(bytes[i] ?? 0);
    offset += 2 + length;
  }
  if (exifOrientation !== null && exifOrientation !== 1) {
    // Preserve display rotation with a minimal orientation-only EXIF block.
    const payload = buildMinimalExifPayload(exifOrientation);
    out.splice(2, 0, 0xff, 0xe1, 0x00, 0x22, ...payload);
  }
  return { bytes: new Uint8Array(out), exifOrientation, stripped };
}

function stripPngPrivacy(bytes: Uint8Array): PrivacyStripResult {
  const out: number[] = [];
  for (let i = 0; i < 8; i++) out.push(bytes[i] ?? 0);
  const view = new DataView(bytes.buffer, bytes.byteOffset, bytes.byteLength);
  const dropped = new Set(["tEXt", "zTXt", "iTXt", "eXIf"]);
  let stripped = false;
  let offset = 8;
  while (offset + 12 <= bytes.length) {
    const length = view.getUint32(offset);
    const type = ascii(bytes, offset + 4, 4);
    const end = offset + 12 + length;
    if (end > bytes.length) break; // corrupt; probe will reject downstream
    if (dropped.has(type)) {
      stripped = true;
    } else {
      for (let i = offset; i < end; i++) out.push(bytes[i] ?? 0);
    }
    offset = end;
  }
  return { bytes: new Uint8Array(out), exifOrientation: null, stripped };
}

function stripWebpPrivacy(bytes: Uint8Array): PrivacyStripResult {
  const out: number[] = [];
  const text = new TextEncoder();
  const riff = text.encode("RIFF");
  const webp = text.encode("WEBP");
  out.push(...riff, 0, 0, 0, 0, ...webp);
  let stripped = false;
  let offset = 12;
  const view = new DataView(bytes.buffer, bytes.byteOffset, bytes.byteLength);
  while (offset + 8 <= bytes.length) {
    const fourcc = ascii(bytes, offset, 4);
    const size = view.getUint32(offset + 4, true);
    const dataEnd = offset + 8 + size + (size % 2);
    if (dataEnd > bytes.length) break; // corrupt; probe will reject downstream
    if (fourcc === "EXIF" || fourcc === "XMP ") {
      stripped = true;
    } else {
      for (let i = offset; i < dataEnd; i++) out.push(bytes[i] ?? 0);
    }
    offset = dataEnd;
  }
  const result = new Uint8Array(out);
  new DataView(result.buffer).setUint32(4, result.length - 8, true);
  return { bytes: result, exifOrientation: null, stripped };
}

/**
 * Removes privacy metadata segments (EXIF/GPS, XMP, IPTC, PNG text chunks)
 * from a clinical image without touching pixel data.
 *
 * For JPEG, a non-1 EXIF orientation is preserved as a minimal
 * orientation-only EXIF block so the image still displays correctly.
 */
export function stripPrivacyMetadata(bytes: Uint8Array, mime: string): PrivacyStripResult {
  const detected = detectImageMime(bytes);
  if (!detected || detected !== mime) return { bytes, exifOrientation: null, stripped: false };
  if (detected === "image/jpeg") return stripJpegPrivacy(bytes);
  if (detected === "image/png") return stripPngPrivacy(bytes);
  return stripWebpPrivacy(bytes);
}
