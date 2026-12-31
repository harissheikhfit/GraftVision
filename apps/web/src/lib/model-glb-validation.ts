/**
 * Minimal GLB (binary glTF) and textual glTF validation for direct model
 * uploads.
 *
 * Parses the containers without a three.js dependency: checks the magic
 * bytes, version, chunk layout, and the embedded JSON for exactly the
 * properties the uploader must guarantee —
 *
 * - well-formed GLB v2 container, or well-formed textual glTF 2.0 JSON,
 * - all buffer/image data embedded (no external URIs; textual glTF may use
 *   `data:` URIs, which are self-contained),
 * - at least one mesh with POSITION attributes (real geometry).
 *
 * Returns the total vertex count, recorded on the model package as upload
 * provenance. Anything else throws GlbValidationFailure with a stable code
 * the caller maps to a user-facing message.
 */

export type GlbValidationErrorCode =
  | "EMPTY"
  | "TOO_LARGE"
  | "BAD_MAGIC"
  | "BAD_VERSION"
  | "TRUNCATED"
  | "BAD_JSON"
  | "EXTERNAL_RESOURCES"
  | "NO_GEOMETRY";

export class GlbValidationFailure extends Error {
  readonly code: GlbValidationErrorCode;

  constructor(code: GlbValidationErrorCode) {
    super(`GLB validation failed: ${code}`);
    this.name = "GlbValidationFailure";
    this.code = code;
  }
}

export interface GlbGeometrySummary {
  /** Total vertex count across all mesh primitives. */
  readonly vertexCount: number;
}

interface GlbJson {
  readonly asset?: unknown;
  readonly buffers?: readonly unknown[] | null;
  readonly images?: readonly unknown[] | null;
  readonly meshes?: readonly unknown[] | null;
  readonly accessors?: readonly unknown[] | null;
}

function readUint32LE(bytes: Uint8Array, offset: number): number {
  return (
    ((bytes[offset] ?? 0) |
      ((bytes[offset + 1] ?? 0) << 8) |
      ((bytes[offset + 2] ?? 0) << 16) |
      ((bytes[offset + 3] ?? 0) << 24)) >>>
    0
  );
}

/** A `data:` URI is self-contained, so it is not an external resource. */
function isEmbeddedDataUri(value: unknown): boolean {
  return typeof value === "string" && value.startsWith("data:");
}

/**
 * Reject any buffer or image that the renderer would fetch from outside the
 * file. GLB binaries must embed everything in chunks; textual glTF may only
 * use self-contained `data:` URIs.
 */
function rejectExternalResources(json: GlbJson, format: "glb" | "gltf"): void {
  const allowDataUris = format === "gltf";
  const buffers = Array.isArray(json.buffers) ? json.buffers : [];
  for (const buffer of buffers) {
    const uri =
      typeof buffer === "object" && buffer !== null
        ? (buffer as { readonly uri?: unknown }).uri
        : undefined;
    if (typeof uri === "string" && !(allowDataUris && isEmbeddedDataUri(uri))) {
      throw new GlbValidationFailure("EXTERNAL_RESOURCES");
    }
  }
  const images = Array.isArray(json.images) ? json.images : [];
  for (const image of images) {
    const record =
      typeof image === "object" && image !== null
        ? (image as { readonly uri?: unknown; readonly bufferView?: unknown })
        : null;
    const embeddedUri = record !== null && allowDataUris && isEmbeddedDataUri(record.uri);
    if (
      !record ||
      (typeof record.uri === "string" && !embeddedUri) ||
      (typeof record.bufferView !== "number" && !embeddedUri)
    ) {
      throw new GlbValidationFailure("EXTERNAL_RESOURCES");
    }
  }
}

/** Count POSITION vertices across every mesh primitive; requires real geometry. */
function summarizeGeometry(json: GlbJson): GlbGeometrySummary {
  const accessors = Array.isArray(json.accessors) ? json.accessors : [];
  let vertexCount = 0;
  let primitives = 0;
  const meshes = Array.isArray(json.meshes) ? json.meshes : [];
  for (const mesh of meshes) {
    const primitivesList =
      typeof mesh === "object" && mesh !== null
        ? (mesh as { readonly primitives?: unknown }).primitives
        : undefined;
    if (!Array.isArray(primitivesList)) {
      continue;
    }
    for (const primitive of primitivesList) {
      const attributes =
        typeof primitive === "object" && primitive !== null
          ? (primitive as { readonly attributes?: unknown }).attributes
          : undefined;
      const positionIndex =
        typeof attributes === "object" && attributes !== null
          ? (attributes as Record<string, unknown>)["POSITION"]
          : undefined;
      if (typeof positionIndex !== "number") {
        continue;
      }
      const accessor = accessors[positionIndex] as
        { readonly count?: unknown; readonly type?: unknown } | undefined;
      if (
        typeof accessor !== "object" ||
        accessor === null ||
        accessor.type !== "VEC3" ||
        typeof accessor.count !== "number" ||
        !Number.isSafeInteger(accessor.count) ||
        accessor.count <= 0
      ) {
        continue;
      }
      primitives += 1;
      vertexCount += accessor.count;
    }
  }
  if (primitives === 0 || vertexCount === 0) {
    throw new GlbValidationFailure("NO_GEOMETRY");
  }
  return { vertexCount };
}

function parseGltfJsonDocument(value: unknown): GlbJson {
  if (typeof value !== "object" || value === null || Array.isArray(value)) {
    throw new GlbValidationFailure("BAD_JSON");
  }
  return value;
}

/**
 * Validate GLB bytes and summarize their geometry.
 *
 * @param bytes raw file bytes
 * @param maxBytes inclusive upper bound enforced before parsing
 */
export function validateGlbBytes(bytes: Uint8Array, maxBytes: number): GlbGeometrySummary {
  if (bytes.length === 0) {
    throw new GlbValidationFailure("EMPTY");
  }
  if (bytes.length > maxBytes) {
    throw new GlbValidationFailure("TOO_LARGE");
  }
  if (bytes.length < 20) {
    throw new GlbValidationFailure("TRUNCATED");
  }
  // Magic: ASCII "glTF".
  if (bytes[0] !== 0x67 || bytes[1] !== 0x6c || bytes[2] !== 0x54 || bytes[3] !== 0x46) {
    throw new GlbValidationFailure("BAD_MAGIC");
  }
  if (readUint32LE(bytes, 4) !== 2) {
    throw new GlbValidationFailure("BAD_VERSION");
  }
  const declaredLength = readUint32LE(bytes, 8);
  if (declaredLength !== bytes.length) {
    throw new GlbValidationFailure("TRUNCATED");
  }
  const firstChunkLength = readUint32LE(bytes, 12);
  const firstChunkType = readUint32LE(bytes, 16);
  // Chunk type JSON: ASCII "JSON" little-endian.
  if (firstChunkType !== 0x4e4f534a) {
    throw new GlbValidationFailure("BAD_JSON");
  }
  const jsonStart = 20;
  const jsonEnd = jsonStart + firstChunkLength;
  if (jsonEnd > bytes.length) {
    throw new GlbValidationFailure("TRUNCATED");
  }
  let json: GlbJson;
  try {
    json = parseGltfJsonDocument(
      JSON.parse(new TextDecoder().decode(bytes.subarray(jsonStart, jsonEnd))),
    );
  } catch (error) {
    if (error instanceof GlbValidationFailure) {
      throw error;
    }
    throw new GlbValidationFailure("BAD_JSON");
  }

  rejectExternalResources(json, "glb");
  return summarizeGeometry(json);
}

/**
 * Validate textual glTF (`.gltf`) content and summarize its geometry. The
 * document must be self-contained: every buffer and image is embedded via a
 * `data:` URI or a buffer view, never a file path or URL.
 *
 * @param text raw file text
 * @param maxBytes inclusive upper bound on the UTF-8 byte size, enforced
 * before parsing
 */
export function validateGltfText(text: string, maxBytes: number): GlbGeometrySummary {
  if (text.length === 0) {
    throw new GlbValidationFailure("EMPTY");
  }
  if (new TextEncoder().encode(text).length > maxBytes) {
    throw new GlbValidationFailure("TOO_LARGE");
  }
  let json: GlbJson;
  try {
    json = parseGltfJsonDocument(JSON.parse(text));
  } catch (error) {
    if (error instanceof GlbValidationFailure) {
      throw error;
    }
    throw new GlbValidationFailure("BAD_JSON");
  }
  // Textual glTF carries its version in the asset block, not a container.
  const assetVersion =
    typeof json.asset === "object" && json.asset !== null
      ? (json.asset as { readonly version?: unknown }).version
      : undefined;
  if (typeof assetVersion !== "string" || !assetVersion.startsWith("2.")) {
    throw new GlbValidationFailure("BAD_VERSION");
  }

  rejectExternalResources(json, "gltf");
  return summarizeGeometry(json);
}
