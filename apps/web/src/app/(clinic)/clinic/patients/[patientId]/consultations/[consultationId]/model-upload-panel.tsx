"use client";

import { useRef, useState } from "react";

import { uploadModelPackageAction } from "./model-upload-actions";

const MAX_GLB_BYTES = 52_428_800;

/**
 * Direct 3D model upload for the consultation workspace. Accepts a `.glb` or
 * self-contained `.gltf` file (e.g. exported from an iPhone LiDAR scan app),
 * validates it client-side, and hands it to the server action for container
 * validation, private storage, and model-package registration.
 */
export function ModelUploadPanel({ consultationId }: { readonly consultationId: string }) {
  const fileInputRef = useRef<HTMLInputElement | null>(null);
  const [pending, setPending] = useState(false);
  const [error, setError] = useState<string | null>(null);
  const [notice, setNotice] = useState<string | null>(null);

  async function handleFile(file: File | undefined): Promise<void> {
    setError(null);
    setNotice(null);
    if (!file) {
      return;
    }
    const fileName = file.name.toLowerCase();
    if (!fileName.endsWith(".glb") && !fileName.endsWith(".gltf")) {
      setError("Choose a .glb or self-contained .gltf file exported from your 3D scan app.");
      return;
    }
    if (file.size < 1 || file.size > MAX_GLB_BYTES) {
      setError("That file is too large — 50 MB maximum.");
      return;
    }
    setPending(true);
    try {
      const formData = new FormData();
      formData.set("file", file);
      formData.set("consultationId", consultationId);
      const result = await uploadModelPackageAction(formData);
      if (result.ok) {
        setNotice(result.message);
      } else {
        setError(result.message);
      }
    } finally {
      setPending(false);
      if (fileInputRef.current) {
        fileInputRef.current.value = "";
      }
    }
  }

  return (
    <div data-testid="model-upload-panel">
      <p>
        Upload a <code>.glb</code> or self-contained <code>.gltf</code> scan (for example, exported
        from an iPhone LiDAR app) to review it in 3D. The file must be self-contained — external
        textures are rejected.
      </p>
      <input
        accept=".glb,.gltf"
        aria-label="Choose a .glb or .gltf 3D model file"
        data-testid="model-upload-input"
        disabled={pending}
        onChange={(event) => {
          void handleFile(event.target.files?.[0]);
        }}
        ref={fileInputRef}
        type="file"
      />
      {pending && (
        <p aria-live="polite" data-testid="model-upload-pending">
          Uploading and validating the 3D model…
        </p>
      )}
      {error && (
        <p data-testid="model-upload-error" role="alert">
          {error}
        </p>
      )}
      {notice && (
        <p aria-live="polite" data-testid="model-upload-notice">
          {notice}
        </p>
      )}
    </div>
  );
}
