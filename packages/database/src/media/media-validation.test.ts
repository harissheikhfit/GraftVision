import { describe, expect, it } from "vitest";

import {
  detectImageMime,
  hasValidSignature,
  probeMediaBytes,
  readImageDimensions,
  stripPrivacyMetadata,
} from "./media-validation";

/** Minimal PNG: signature + IHDR with width/height, CRC omitted (probe does not verify it). */
function pngBytes(width: number, height: number): Uint8Array {
  const bytes = new Uint8Array(33);
  bytes.set([0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a]);
  const view = new DataView(bytes.buffer);
  view.setUint32(8, 13);
  bytes.set([0x49, 0x48, 0x44, 0x52], 12);
  view.setUint32(16, width);
  view.setUint32(20, height);
  bytes[24] = 8; // bit depth
  bytes[25] = 2; // colour type
  return bytes;
}

/** Minimal JPEG: SOI + APP0 + SOF0 carrying width/height. */
function jpegBytes(width: number, height: number): Uint8Array {
  const bytes = new Uint8Array([
    0xff,
    0xd8, // SOI
    0xff,
    0xe0,
    0x00,
    0x10,
    0x4a,
    0x46,
    0x49,
    0x46,
    0x00,
    0x01,
    0x01,
    0x00,
    0x00,
    0x01,
    0x00,
    0x01,
    0x00,
    0x00, // APP0
    0xff,
    0xc0,
    0x00,
    0x0b,
    0x08,
    (height >> 8) & 0xff,
    height & 0xff,
    (width >> 8) & 0xff,
    width & 0xff,
    0x01,
    0x01,
    0x11,
    0x00, // SOF0 (1 component)
    0xff,
    0xd9, // EOI
  ]);
  return bytes;
}

/** Minimal WebP VP8X canvas. */
function webpVp8xBytes(width: number, height: number): Uint8Array {
  const bytes = new Uint8Array(30);
  const text = new TextEncoder();
  bytes.set(text.encode("RIFF"), 0);
  const view = new DataView(bytes.buffer);
  view.setUint32(4, 22, true);
  bytes.set(text.encode("WEBP"), 8);
  bytes.set(text.encode("VP8X"), 12);
  view.setUint32(16, 10, true);
  bytes[20] = 0; // flags
  const w = width - 1;
  const h = height - 1;
  bytes[21] = w & 0xff;
  bytes[22] = (w >> 8) & 0xff;
  bytes[23] = (w >> 16) & 0xff;
  bytes[24] = h & 0xff;
  bytes[25] = (h >> 8) & 0xff;
  bytes[26] = (h >> 16) & 0xff;
  return bytes;
}

/** Minimal WebP lossy (VP8) frame. */
function webpVp8LossyBytes(width: number, height: number): Uint8Array {
  const bytes = new Uint8Array(40);
  const text = new TextEncoder();
  bytes.set(text.encode("RIFF"), 0);
  bytes.set(text.encode("WEBP"), 8);
  bytes.set(text.encode("VP8 "), 12);
  bytes[23] = 0x9d;
  bytes[24] = 0x01;
  bytes[25] = 0x2a;
  bytes[26] = width & 0xff;
  bytes[27] = ((width >> 8) & 0x3f) | 0x00;
  bytes[28] = height & 0xff;
  bytes[29] = (height >> 8) & 0x3f;
  return bytes;
}

/** Minimal WebP lossless (VP8L) frame. */
function webpVp8LosslessBytes(width: number, height: number): Uint8Array {
  const bytes = new Uint8Array(30);
  const text = new TextEncoder();
  bytes.set(text.encode("RIFF"), 0);
  bytes.set(text.encode("WEBP"), 8);
  bytes.set(text.encode("VP8L"), 12);
  const w = width - 1;
  const h = height - 1;
  bytes[21] = 0x2f;
  bytes[22] = w & 0xff;
  bytes[23] = ((w >> 8) & 0x3f) | (((h & 0x03) << 6) & 0xff);
  bytes[24] = (h >> 2) & 0xff;
  bytes[25] = ((h >> 10) & 0x0f) | 0x00;
  return bytes;
}

describe("detectImageMime", () => {
  it("detects JPEG from SOI magic bytes", () => {
    expect(detectImageMime(jpegBytes(100, 200))).toBe("image/jpeg");
  });
  it("detects PNG from the 8-byte signature", () => {
    expect(detectImageMime(pngBytes(100, 200))).toBe("image/png");
  });
  it("detects WebP from RIFF/WEBP", () => {
    expect(detectImageMime(webpVp8xBytes(100, 200))).toBe("image/webp");
  });
  it("returns null for GIF streams", () => {
    const gif = new TextEncoder().encode("GIF89a" + "x".repeat(20));
    expect(detectImageMime(gif)).toBeNull();
  });
  it("returns null for short or random streams", () => {
    expect(detectImageMime(new Uint8Array([1, 2, 3]))).toBeNull();
    expect(detectImageMime(new Uint8Array(64).fill(0x41))).toBeNull();
  });
});

describe("readImageDimensions", () => {
  it("reads JPEG SOF dimensions", () => {
    expect(readImageDimensions(jpegBytes(640, 480))).toEqual({ height: 480, width: 640 });
  });
  it("reads PNG IHDR dimensions", () => {
    expect(readImageDimensions(pngBytes(300, 150))).toEqual({ height: 150, width: 300 });
  });
  it("reads WebP VP8X canvas dimensions", () => {
    expect(readImageDimensions(webpVp8xBytes(320, 240))).toEqual({ height: 240, width: 320 });
  });
  it("reads WebP lossy dimensions", () => {
    expect(readImageDimensions(webpVp8LossyBytes(200, 100))).toEqual({ height: 100, width: 200 });
  });
  it("reads WebP lossless dimensions", () => {
    expect(readImageDimensions(webpVp8LosslessBytes(200, 100))).toEqual({
      height: 100,
      width: 200,
    });
  });
  it("returns null for a truncated JPEG", () => {
    expect(readImageDimensions(new Uint8Array([0xff, 0xd8, 0xff]))).toBeNull();
  });
});

describe("probeMediaBytes", () => {
  it("probes a valid PNG cleanly", () => {
    const probe = probeMediaBytes(pngBytes(800, 600), "image/png");
    expect(probe.signatureOk).toBe(true);
    expect(probe.detectedMime).toBe("image/png");
    expect(probe.malformedReason).toBeNull();
    expect(probe.width).toBe(800);
    expect(probe.height).toBe(600);
  });
  it("flags a signature mismatch (PNG bytes declared as JPEG)", () => {
    const probe = probeMediaBytes(pngBytes(100, 100), "image/jpeg");
    expect(probe.signatureOk).toBe(false);
    expect(probe.malformedReason).toBe("signature_mismatch");
    expect(probe.detectedMime).toBe("image/png");
  });
  it("flags an unsupported declared MIME", () => {
    const probe = probeMediaBytes(pngBytes(100, 100), "image/gif");
    expect(probe.malformedReason).toBe("unsupported_mime");
  });
  it("flags a truncated stream", () => {
    // Valid JPEG magic + complete APP0 segment, but truncated before any SOF.
    const truncated = new Uint8Array([
      0xff, 0xd8, 0xff, 0xe0, 0x00, 0x10, 0x4a, 0x46, 0x49, 0x46, 0x00, 0x01, 0x01, 0x00, 0x00,
      0x01, 0x00, 0x01,
    ]);
    const probe = probeMediaBytes(truncated, "image/jpeg");
    expect(probe.malformedReason).toBe("truncated_stream");
    expect(probe.signatureOk).toBe(true);
  });
  it("flags absurd dimensions as invalid", () => {
    const probe = probeMediaBytes(pngBytes(99999, 99999), "image/png");
    expect(probe.malformedReason).toBe("invalid_dimensions");
  });
  it("rejects tiny dimensions below the sanity floor", () => {
    const probe = probeMediaBytes(pngBytes(10, 10), "image/png");
    expect(probe.malformedReason).toBe("invalid_dimensions");
  });
});

describe("hasValidSignature", () => {
  it("keeps back-compat with the pre-upload gates", () => {
    expect(hasValidSignature(jpegBytes(10, 10), "image/jpeg")).toBe(true);
    expect(hasValidSignature(jpegBytes(10, 10), "image/png")).toBe(false);
    expect(hasValidSignature(pngBytes(10, 10), "image/png")).toBe(true);
  });
});

describe("stripPrivacyMetadata", () => {
  /** Builds a JPEG: SOI + APP1 Exif (orientation) + APP13 + SOF0 + EOI. */
  function jpegWithExif(orientation: number): Uint8Array {
    const exif = new Uint8Array([
      0x45,
      0x78,
      0x69,
      0x66,
      0x00,
      0x00, // "Exif\0\0"
      0x49,
      0x49,
      0x2a,
      0x00,
      0x08,
      0x00,
      0x00,
      0x00, // II*\0, IFD at 8
      0x01,
      0x00, // one entry
      0x12,
      0x01,
      0x03,
      0x00,
      0x01,
      0x00,
      0x00,
      0x00, // tag 0x0112 SHORT x1
      orientation & 0xff,
      (orientation >> 8) & 0xff,
      0x00,
      0x00, // value
      0x00,
      0x00,
      0x00,
      0x00, // next IFD
      // Fake GPS payload to prove privacy removal (tag 0x8825 would live here).
      0x47,
      0x50,
      0x53,
      0x2d,
      0x44,
      0x41,
      0x54,
      0x41,
    ]);
    const app13 = new TextEncoder().encode("Photoshop-IPTC");
    const sof = new Uint8Array([
      0xff, 0xc0, 0x00, 0x0b, 0x08, 0x01, 0xe0, 0x02, 0x80, 0x01, 0x11, 0x00,
    ]);
    const parts = [
      new Uint8Array([0xff, 0xd8, 0xff, 0xe1, 0x00, 0x00]),
      exif,
      new Uint8Array([0xff, 0xed, 0x00, 0x00]),
      app13,
      sof,
      new Uint8Array([0xff, 0xd9]),
    ];
    // Patch segment lengths: APP1 = 2 + exif.length, APP13 = 2 + app13.length.
    (parts[0] as Uint8Array)[4] = ((2 + exif.length) >> 8) & 0xff;
    (parts[0] as Uint8Array)[5] = (2 + exif.length) & 0xff;
    (parts[2] as Uint8Array)[2] = ((2 + app13.length) >> 8) & 0xff;
    (parts[2] as Uint8Array)[3] = (2 + app13.length) & 0xff;
    const total = parts.reduce((n, p) => n + p.length, 0);
    const out = new Uint8Array(total);
    let at = 0;
    for (const p of parts) {
      out.set(p, at);
      at += p.length;
    }
    return out;
  }

  it("strips JPEG Exif/APP13 but preserves a non-1 orientation minimally", () => {
    const { bytes, stripped, exifOrientation } = stripPrivacyMetadata(
      jpegWithExif(6),
      "image/jpeg",
    );
    expect(stripped).toBe(true);
    expect(exifOrientation).toBe(6);
    // GPS-looking payload is gone; only the minimal orientation EXIF remains.
    const text = new TextDecoder("latin1").decode(bytes);
    expect(text).not.toContain("GPS-DATA");
    expect(text).not.toContain("Photoshop-IPTC");
    expect(detectImageMime(bytes)).toBe("image/jpeg");
    expect(readImageDimensions(bytes)).toEqual({ height: 480, width: 640 });
    // The preserved orientation is still parseable from the minimal block.
    const minimal = stripPrivacyMetadata(bytes, "image/jpeg");
    expect(minimal.exifOrientation).toBe(6);
    expect(minimal.stripped).toBe(true);
  });

  it("drops JPEG Exif entirely when orientation is normal", () => {
    const { bytes, stripped, exifOrientation } = stripPrivacyMetadata(
      jpegWithExif(1),
      "image/jpeg",
    );
    expect(stripped).toBe(true);
    expect(exifOrientation).toBe(1);
    const text = new TextDecoder("latin1").decode(bytes);
    expect(text).not.toContain("Exif");
    expect(readImageDimensions(bytes)).toEqual({ height: 480, width: 640 });
  });

  it("leaves a clean JPEG untouched", () => {
    const clean = jpegBytes(100, 100);
    const { bytes, stripped } = stripPrivacyMetadata(clean, "image/jpeg");
    expect(stripped).toBe(false);
    expect(bytes).toEqual(clean);
  });

  it("strips PNG text chunks and keeps IHDR", () => {
    const png = pngBytes(300, 150);
    const text = new TextEncoder();
    const chunk = new Uint8Array(4 + 4 + 7 + 4);
    new DataView(chunk.buffer).setUint32(0, 7);
    chunk.set(text.encode("tEXt"), 4);
    chunk.set(text.encode("Title\0X"), 8);
    const withText = new Uint8Array(png.length + chunk.length);
    withText.set(png);
    withText.set(chunk, png.length);
    const { bytes, stripped } = stripPrivacyMetadata(withText, "image/png");
    expect(stripped).toBe(true);
    expect(readImageDimensions(bytes)).toEqual({ height: 150, width: 300 });
    expect(new TextDecoder("latin1").decode(bytes)).not.toContain("Title");
  });

  it("strips WebP EXIF chunks and repairs the RIFF size", () => {
    const base = webpVp8xBytes(320, 240);
    const text = new TextEncoder();
    const exifChunk = new Uint8Array(8 + 4);
    exifChunk.set(text.encode("EXIF"), 0);
    new DataView(exifChunk.buffer).setUint32(4, 4, true);
    exifChunk.set([1, 2, 3, 4], 8);
    const withExif = new Uint8Array(base.length + exifChunk.length);
    withExif.set(base);
    withExif.set(exifChunk, base.length);
    new DataView(withExif.buffer).setUint32(4, withExif.length - 8, true);
    const { bytes, stripped } = stripPrivacyMetadata(withExif, "image/webp");
    expect(stripped).toBe(true);
    expect(new DataView(bytes.buffer).getUint32(4, true)).toBe(bytes.length - 8);
    expect(readImageDimensions(bytes)).toEqual({ height: 240, width: 320 });
  });

  it("refuses to sanitise when the stream does not match the declared mime", () => {
    const png = pngBytes(64, 64);
    const { bytes, stripped } = stripPrivacyMetadata(png, "image/jpeg");
    expect(stripped).toBe(false);
    expect(bytes).toBe(png);
  });
});
