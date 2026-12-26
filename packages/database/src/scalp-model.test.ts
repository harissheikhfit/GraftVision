import { describe, expect, it, vi } from "vitest";

import { createUploadModelPackage, listModelPackages } from "./scalp-model";
import { DatabaseBoundaryError } from "./server";

const input = {
  applicationSessionId: "11111111-1111-4111-8111-111111111111",
  providerIdentityId: "22222222-2222-4222-8222-222222222222",
  consultationId: "33333333-3333-4333-8333-333333333333",
};

const row = {
  model_package_id: "44444444-4444-4444-8444-444444444444",
  model_mode: "surface_mesh",
  artifact_type: "surface_mesh",
  engine_name: "COLMAP",
  engine_version: "4.1.1",
  geometry_revision: 2,
  created_at: new Date("2026-10-01T10:00:00.000Z"),
};

describe("listModelPackages", () => {
  it("maps the database listing to package summaries", async () => {
    const query = vi.fn().mockResolvedValue({ rows: [row] });

    await expect(listModelPackages({ query }, input)).resolves.toEqual([
      {
        artifactType: "surface_mesh",
        createdAt: row.created_at,
        engineName: "COLMAP",
        engineVersion: "4.1.1",
        geometryRevision: 2,
        id: "44444444-4444-4444-8444-444444444444",
        modelMode: "surface_mesh",
      },
    ]);
    expect(query).toHaveBeenCalledTimes(1);
    const firstCall = query.mock.calls[0] as [string, readonly unknown[]] | undefined;
    expect(firstCall?.[0]).toContain("list_scalp_model_packages");
    expect(firstCall?.[1]).toEqual([
      input.applicationSessionId,
      input.providerIdentityId,
      input.consultationId,
    ]);
  });

  it("returns an empty list when the consultation has no packages", async () => {
    const query = vi.fn().mockResolvedValue({ rows: [] });

    await expect(listModelPackages({ query }, input)).resolves.toEqual([]);
  });

  it("rejects an invalid consultation id before touching the database", async () => {
    const query = vi.fn();

    await expect(
      listModelPackages({ query }, { ...input, consultationId: "not-a-uuid" }),
    ).rejects.toBeInstanceOf(DatabaseBoundaryError);
    expect(query).not.toHaveBeenCalled();
  });
});

describe("createUploadModelPackage", () => {
  const uploadInput = {
    applicationSessionId: "11111111-1111-4111-8111-111111111111",
    providerIdentityId: "22222222-2222-4222-8222-222222222222",
    consultationId: "33333333-3333-4333-8333-333333333333",
    uploadObjectKey:
      "clinics/11111111-1111-4111-8111-111111111111/patients/66666666-6666-4666-8666-666666666666/models/33333333-3333-4333-8333-333333333333/model-original/model/77777777-7777-4777-8777-777777777777/v0001/original.glb",
    uploadChecksum: "a".repeat(64),
    uploadByteSize: 1024,
    uploadVertexCount: 512,
  };

  it("passes the validated upload metadata to the database function", async () => {
    const query = vi.fn().mockResolvedValue({
      rows: [
        {
          model_package_id: "88888888-8888-4888-8888-888888888888",
          model_mode: "surface_mesh",
          is_new: true,
        },
      ],
    });

    await expect(createUploadModelPackage({ query }, uploadInput)).resolves.toEqual({
      id: "88888888-8888-4888-8888-888888888888",
      isNew: true,
      modelMode: "surface_mesh",
    });
    expect(query).toHaveBeenCalledTimes(1);
    const firstCall = query.mock.calls[0] as [string, readonly unknown[]] | undefined;
    expect(firstCall?.[0]).toContain("create_scalp_model_package_from_upload");
    expect(firstCall?.[1]).toEqual([
      uploadInput.applicationSessionId,
      uploadInput.providerIdentityId,
      uploadInput.consultationId,
      uploadInput.uploadObjectKey,
      uploadInput.uploadChecksum,
      uploadInput.uploadByteSize,
      uploadInput.uploadVertexCount,
    ]);
  });

  it("reports a duplicate upload as not new", async () => {
    const query = vi.fn().mockResolvedValue({
      rows: [
        {
          model_package_id: "88888888-8888-4888-8888-888888888888",
          model_mode: "surface_mesh",
          is_new: false,
        },
      ],
    });

    await expect(createUploadModelPackage({ query }, uploadInput)).resolves.toMatchObject({
      isNew: false,
    });
  });

  it("rejects an empty object key before touching the database", async () => {
    const query = vi.fn();

    await expect(
      createUploadModelPackage({ query }, { ...uploadInput, uploadObjectKey: "" }),
    ).rejects.toBeInstanceOf(DatabaseBoundaryError);
    expect(query).not.toHaveBeenCalled();
  });
});
