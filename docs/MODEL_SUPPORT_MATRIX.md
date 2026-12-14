# 3D Model Support Matrix (MODEL-001)

How GraftVision accepts, validates, stores, and renders uploaded 3D scalp
models. Reconstruction stays behind the disabled COLMAP proof-of-concept
flag — direct uploads never fabricate reconstruction-pipeline rows.

## Accepted upload formats

| Format | Extension | Container | Version | Status |
|---|---|---|---|---|
| GLB (binary glTF) | `.glb` | Binary container, magic `glTF` | 2 only | Supported |
| glTF (textual) | `.gltf` | UTF-8 JSON document | `asset.version` `2.x` | Supported, self-contained only |

Validation is dependency-free (`apps/web/src/lib/model-glb-validation.ts`):
no three.js is loaded to decide whether a file is acceptable.

## Safe format limits

| Limit | Value | Failure code |
|---|---|---|
| Empty file | 0 bytes | `EMPTY` |
| Maximum size | 50 MiB (52,428,800 bytes), enforced before parsing | `TOO_LARGE` |
| Container magic | ASCII `glTF` in the first 4 bytes (GLB) | `BAD_MAGIC` |
| Container/document version | GLB v2; textual glTF `asset.version` `2.x` | `BAD_VERSION` |
| Truncation | Declared length must equal actual length | `TRUNCATED` |
| JSON chunk | First chunk must be `JSON` and parse | `BAD_JSON` |
| External resources | Buffers/images must be embedded. GLB: no `uri` strings at all. Textual glTF: only self-contained `data:` URIs or buffer views | `EXTERNAL_RESOURCES` |
| Geometry | At least one mesh primitive with `POSITION` accessor (`VEC3`, positive integer count) | `NO_GEOMETRY` |

Foreign files (PNG/JPEG bytes, plain text, `.obj`, …) fail `BAD_MAGIC` and
are rejected before any parsing. Oversized files are rejected before any
parsing. Textual glTF with `http(s):`, relative, or `file:` URIs fails
`EXTERNAL_RESOURCES` — the pipeline only stores files that render with zero
network fetches.

## Provenance recorded per package

Direct uploads record a `direct_upload` source kind on
`scalp_model_package` (migration `20260929240502`):

- `upload_object_key` — private clinical storage key (never exposed to the browser; served via short-lived signed URLs)
- `upload_checksum` — SHA-256 of the exact uploaded bytes; re-uploading identical bytes to the same consultation returns the existing package (unique index on `(consultation_id, upload_checksum)`)
- `upload_byte_size` — 1 … 52,428,800
- `upload_vertex_count` — total `POSITION` vertices counted by the validator
- `engine_name = 'direct-upload-v1'`, `execution_mode = 'upload'`
- `geometry_revision` — monotonically increasing per consultation (version binding for screenshots, MODEL-003)

A check constraint (`scalp_model_package_source_coherence_check`)
guarantees a `direct_upload` package never carries reconstruction-pipeline
references and vice versa.

## Viewer rendering modes

| `model_mode` | Artifact | Renderer |
|---|---|---|
| `synthetic_mesh` | GLB | three.js GLTFLoader |
| `surface_mesh` | GLB / textual glTF | three.js GLTFLoader |
| `sparse_point_cloud` | PLY | three.js PLYLoader |
| `dense_point_cloud` | PLY | three.js PLYLoader |

Unknown modes render a safe non-loading state; nothing is fetched.

## Reconstruction boundary

Direct uploads are **not** reconstruction inputs. The reconstruction engine
vocabulary (`recon-engine-synthetic-v1`, `COLMAP`, `direct-upload-v1`) keeps
`COLMAP` behind its disabled flag; an uploaded model is recorded as
`direct-upload-v1`/`upload` and can never be mistaken for a reconstructed
package by the coherence check.

## Browser / device matrix

| Environment | WebGL2 | WebGL1 fallback | Status |
|---|---|---|---|
| Desktop Chrome / Edge | yes | n/a | Renders; keyboard + mouse controls |
| Desktop Firefox | yes | n/a | Renders; keyboard + mouse controls |
| Desktop Safari | yes | n/a | Renders; keyboard + mouse controls |
| iOS Safari (iPhone LiDAR export source) | yes | n/a | **Pending physical hardware verification** |
| Android Chrome | yes | yes | **Pending physical hardware verification** |
| No WebGL (disabled / very old device) | no | no | Static fallback: package summary + retry, no fetch |

Real-hardware rows stay open: no physical-device testing has been performed.
`prefers-reduced-motion` disables auto-rotate even when requested.

## Security / privacy notes

- Model bytes live in private clinical storage (`model-original` object class); the table stores keys, never bytes.
- RLS is enabled and forced on `scalp_model_package`; no ordinary access policies exist — all reads/writes go through doctor-gated `graftvision_private` functions.
- `read_scalp_model_package` exposes `upload_object_key` only to the server-side artifact route, which mints a short-lived signed URL for the verified doctor's session.
