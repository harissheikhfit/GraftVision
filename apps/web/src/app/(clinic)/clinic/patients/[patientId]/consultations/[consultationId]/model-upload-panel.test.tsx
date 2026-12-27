import { fireEvent, render, screen, waitFor } from "@testing-library/react";
import userEvent from "@testing-library/user-event";
import { beforeEach, describe, expect, it, vi } from "vitest";

import { uploadModelPackageAction } from "./model-upload-actions";
import { ModelUploadPanel } from "./model-upload-panel";

vi.mock("./model-upload-actions", () => ({
  uploadModelPackageAction: vi.fn(),
}));

const mockedAction = vi.mocked(uploadModelPackageAction);
const consultationId = "33333333-3333-4333-8333-333333333333";

function glbFile(name: string, size = 1024): File {
  const bytes = new Uint8Array(size);
  return new File([bytes], name, { type: "model/gltf-binary" });
}

beforeEach(() => {
  vi.clearAllMocks();
  mockedAction.mockResolvedValue({ message: "3D model uploaded.", ok: true });
});

describe("ModelUploadPanel", () => {
  it("rejects non-model files before touching the server", () => {
    render(<ModelUploadPanel consultationId={consultationId} />);

    fireEvent.change(screen.getByTestId("model-upload-input"), {
      target: { files: [glbFile("scan.obj")] },
    });

    expect(screen.getByTestId("model-upload-error")).toHaveTextContent(
      "Choose a .glb or self-contained .gltf file",
    );
    expect(mockedAction).not.toHaveBeenCalled();
  });

  it("accepts .gltf files client-side", () => {
    render(<ModelUploadPanel consultationId={consultationId} />);

    fireEvent.change(screen.getByTestId("model-upload-input"), {
      target: { files: [glbFile("scan.gltf")] },
    });

    expect(screen.queryByTestId("model-upload-error")).not.toBeInTheDocument();
    expect(mockedAction).toHaveBeenCalled();
  });

  it("rejects oversized files before touching the server", () => {
    render(<ModelUploadPanel consultationId={consultationId} />);

    fireEvent.change(screen.getByTestId("model-upload-input"), {
      target: { files: [glbFile("scan.glb", 52_428_801)] },
    });

    expect(screen.getByTestId("model-upload-error")).toHaveTextContent("too large");
    expect(mockedAction).not.toHaveBeenCalled();
  });

  it("submits a valid file and shows the success notice", async () => {
    const user = userEvent.setup();
    render(<ModelUploadPanel consultationId={consultationId} />);

    await user.upload(screen.getByTestId("model-upload-input"), glbFile("scan.glb"));

    await waitFor(() => {
      expect(mockedAction).toHaveBeenCalledTimes(1);
    });
    const formData = mockedAction.mock.calls[0]?.[0];
    expect(formData?.get("consultationId")).toBe(consultationId);
    expect((formData?.get("file") as File).name).toBe("scan.glb");
    expect(await screen.findByTestId("model-upload-notice")).toHaveTextContent(
      "3D model uploaded.",
    );
  });

  it("shows the server error message when the upload fails", async () => {
    const user = userEvent.setup();
    mockedAction.mockResolvedValue({ message: "The 3D model could not be uploaded.", ok: false });
    render(<ModelUploadPanel consultationId={consultationId} />);

    await user.upload(screen.getByTestId("model-upload-input"), glbFile("scan.glb"));

    expect(await screen.findByTestId("model-upload-error")).toHaveTextContent(
      "could not be uploaded",
    );
  });
});
