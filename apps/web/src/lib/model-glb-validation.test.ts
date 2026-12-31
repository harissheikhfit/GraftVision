import { describe, expect, it } from "vitest";

import { GlbValidationFailure, validateGlbBytes, validateGltfText } from "./model-glb-validation";

const MAX_BYTES = 52_428_800;

/** Build a minimal in-memory GLB with the given JSON chunk. */
function buildGlb(json: unknown, version = 2): Uint8Array {
  const jsonBytes = new TextEncoder().encode(JSON.stringify(json));
  // Pad the JSON chunk to a 4-byte boundary with spaces, per the spec.
  const paddedLength = Math.ceil(jsonBytes.length / 4) * 4;
  const padded = new Uint8Array(paddedLength).fill(0x20);
  padded.set(jsonBytes);
  const total = 12 + 8 + paddedLength;
  const bytes = new Uint8Array(total);
  // Magic "glTF".
  bytes.set([0x67, 0x6c, 0x54, 0x46], 0);
  const view = new DataView(bytes.buffer);
  view.setUint32(4, version, true);
  view.setUint32(8, total, true);
  view.setUint32(12, paddedLength, true);
  // Chunk type "JSON".
  view.setUint32(16, 0x4e4f534a, true);
  bytes.set(padded, 20);
  return bytes;
}

function validJson() {
  return {
    asset: { version: "2.0" },
    accessors: [{ bufferView: 0, componentType: 5126, count: 120, type: "VEC3" }],
    meshes: [{ primitives: [{ attributes: { POSITION: 0 } }] }],
  };
}

function expectFailure(bytes: Uint8Array, code: string, maxBytes: number = MAX_BYTES): void {
  try {
    validateGlbBytes(bytes, maxBytes);
  } catch (error) {
    expect(error).toBeInstanceOf(GlbValidationFailure);
    expect((error as GlbValidationFailure).code).toBe(code);
    return;
  }
  throw new Error(`expected GlbValidationFailure(${code})`);
}

describe("validateGlbBytes", () => {
  it("accepts a well-formed embedded GLB and counts vertices", () => {
    const json = validJson();
    json.meshes.push({ primitives: [{ attributes: { POSITION: 0 } }] });

    expect(validateGlbBytes(buildGlb(json), MAX_BYTES)).toEqual({ vertexCount: 240 });
  });

  it("rejects an empty file", () => {
    expectFailure(new Uint8Array(0), "EMPTY");
  });

  it("rejects an oversized file before parsing", () => {
    expectFailure(buildGlb(validJson()), "TOO_LARGE", 10);
  });

  it("rejects a bad magic", () => {
    const bytes = buildGlb(validJson());
    bytes[0] = 0x00;

    expectFailure(bytes, "BAD_MAGIC");
  });

  it("rejects a non-v2 container", () => {
    expectFailure(buildGlb(validJson(), 1), "BAD_VERSION");
  });

  it("rejects a truncated container", () => {
    const bytes = buildGlb(validJson());
    const view = new DataView(bytes.buffer);
    view.setUint32(8, bytes.length + 8, true);

    expectFailure(bytes, "TRUNCATED");
  });

  it("rejects external buffer URIs", () => {
    const json = { ...validJson(), buffers: [{ uri: "external.bin", byteLength: 8 }] };

    expectFailure(buildGlb(json), "EXTERNAL_RESOURCES");
  });

  it("rejects external image URIs", () => {
    const json = { ...validJson(), images: [{ uri: "texture.png" }] };

    expectFailure(buildGlb(json), "EXTERNAL_RESOURCES");
  });

  it("rejects a GLB with no geometry", () => {
    expectFailure(buildGlb({ asset: { version: "2.0" } }), "NO_GEOMETRY");
  });

  it("rejects primitives without POSITION attributes", () => {
    const json = {
      asset: { version: "2.0" },
      accessors: [{ count: 10, type: "VEC3" }],
      meshes: [{ primitives: [{ attributes: { NORMAL: 0 } }] }],
    };

    expectFailure(buildGlb(json), "NO_GEOMETRY");
  });

  it("rejects foreign files that are not 3D models", () => {
    // PNG signature.
    expectFailure(
      new Uint8Array([
        0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0,
      ]),
      "BAD_MAGIC",
    );
    // JPEG signature.
    expectFailure(
      new Uint8Array([0xff, 0xd8, 0xff, 0xe0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0]),
      "BAD_MAGIC",
    );
    // Plain text is not a model either.
    expectFailure(
      new TextEncoder().encode("this is definitely not a 3D model file!!"),
      "BAD_MAGIC",
    );
  });
});

function expectGltfFailure(text: string, code: string, maxBytes: number = MAX_BYTES): void {
  try {
    validateGltfText(text, maxBytes);
  } catch (error) {
    expect(error).toBeInstanceOf(GlbValidationFailure);
    expect((error as GlbValidationFailure).code).toBe(code);
    return;
  }
  throw new Error(`expected GlbValidationFailure(${code})`);
}

function validGltfDocument() {
  return {
    asset: { version: "2.0" },
    accessors: [{ bufferView: 0, componentType: 5126, count: 64, type: "VEC3" }],
    bufferViews: [{ buffer: 0, byteLength: 768 }],
    buffers: [{ uri: "data:application/octet-stream;base64,AAAA", byteLength: 768 }],
    meshes: [{ primitives: [{ attributes: { POSITION: 0 } }] }],
  };
}

describe("validateGltfText", () => {
  it("accepts a self-contained textual glTF document and counts vertices", () => {
    expect(validateGltfText(JSON.stringify(validGltfDocument()), MAX_BYTES)).toEqual({
      vertexCount: 64,
    });
  });

  it("rejects an empty document", () => {
    expectGltfFailure("", "EMPTY");
  });

  it("rejects an oversized document before parsing", () => {
    expectGltfFailure(JSON.stringify(validGltfDocument()), "TOO_LARGE", 10);
  });

  it("rejects non-JSON text", () => {
    expectGltfFailure("not json at all", "BAD_JSON");
  });

  it("rejects a non-2.0 asset version", () => {
    const document = { ...validGltfDocument(), asset: { version: "1.0" } };

    expectGltfFailure(JSON.stringify(document), "BAD_VERSION");
  });

  it("rejects external buffer file references", () => {
    const document = {
      ...validGltfDocument(),
      buffers: [{ uri: "model.bin", byteLength: 768 }],
    };

    expectGltfFailure(JSON.stringify(document), "EXTERNAL_RESOURCES");
  });

  it("rejects remote image URLs", () => {
    const document = {
      ...validGltfDocument(),
      images: [{ uri: "https://cdn.example.test/texture.png" }],
    };

    expectGltfFailure(JSON.stringify(document), "EXTERNAL_RESOURCES");
  });

  it("rejects a document with no geometry", () => {
    expectGltfFailure(JSON.stringify({ asset: { version: "2.0" } }), "NO_GEOMETRY");
  });
});
