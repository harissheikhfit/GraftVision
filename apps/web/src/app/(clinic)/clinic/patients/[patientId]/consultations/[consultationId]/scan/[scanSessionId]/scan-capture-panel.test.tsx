import { fireEvent, render, screen, waitFor, within } from "@testing-library/react";
import { beforeEach, describe, expect, it, vi } from "vitest";

import {
  acknowledgeScanRealtimeAction,
  getMediaThumbnailUrlAction,
  getScanCaptureCompletionAction,
  getScanCapturePreviewUrlAction,
  getScanCaptureQualityAction,
  getScanCaptureStateAction,
  getScanRealtimeChannelAction,
  getScanRealtimeEventsAction,
  recordScanCaptureStepAction,
  revokeScanCaptureSessionAction,
  uploadScanCaptureAction,
  type ScanCaptureStateResult,
} from "./scan-capture-actions";
import {
  formatCaptureCountdown,
  ScanCapturePanel,
  shotUploadStatusLabel,
} from "./scan-capture-panel";

vi.mock("./scan-capture-actions", () => ({
  acknowledgeScanRealtimeAction: vi.fn(),
  getMediaThumbnailUrlAction: vi.fn(),
  getScanCaptureCompletionAction: vi.fn(),
  getScanCapturePreviewUrlAction: vi.fn(),
  getScanCaptureQualityAction: vi.fn(),
  getScanCaptureStateAction: vi.fn(),
  getScanRealtimeChannelAction: vi.fn(),
  getScanRealtimeEventsAction: vi.fn(),
  recordScanCaptureStepAction: vi.fn(),
  revokeScanCaptureSessionAction: vi.fn(),
  uploadScanCaptureAction: vi.fn(),
}));

const scanSessionId = "11111111-1111-4111-8111-111111111111";

function mockState(overrides: Partial<ScanCaptureStateResult> = {}) {
  const base: ScanCaptureStateResult = {
    captureRevision: 1,
    captureStatus: "capturing",
    completedAt: null,
    completedSteps: ["front"],
    currentStep: "left_profile",
    expiresAt: new Date(Date.now() + 3_600_000).toISOString(),
    lastActivityAt: new Date().toISOString(),
    retakeCounts: {},
    sessionRevision: 1,
    startedAt: new Date().toISOString(),
    status: "paired",
  };
  vi.mocked(getScanCaptureStateAction).mockResolvedValue({ ...base, ...overrides });
  vi.mocked(getScanCaptureQualityAction).mockResolvedValue([]);
  vi.mocked(getScanCaptureCompletionAction).mockResolvedValue([]);
  vi.mocked(getMediaThumbnailUrlAction).mockResolvedValue(null);
  vi.mocked(getScanCapturePreviewUrlAction).mockResolvedValue(null);
  vi.mocked(recordScanCaptureStepAction).mockResolvedValue({
    captureRevision: 2,
    currentStep: "left_profile",
    ok: true,
  });
  vi.mocked(uploadScanCaptureAction).mockResolvedValue({
    assetId: "22222222-2222-4222-8222-222222222222",
    ok: true,
    qualityReasonCode: null,
    qualityRevision: 1,
    qualityState: "passed",
    validationStatus: "validated",
  });
  vi.mocked(revokeScanCaptureSessionAction).mockResolvedValue({ ok: true });
  // SCAN-004 — realtime channel: unauthorised (null) by default so the
  // subscription is skipped unless a test opts in.
  vi.mocked(getScanRealtimeChannelAction).mockResolvedValue(null);
  vi.mocked(getScanRealtimeEventsAction).mockResolvedValue([]);
  vi.mocked(acknowledgeScanRealtimeAction).mockResolvedValue({
    acknowledgedSequence: 0,
    currentSequence: 0,
  });
}

function stubCapturePipeline() {
  // Deterministic stand-ins for browser capture primitives so the local
  // capture → review → retake path is testable without a real camera.
  const bitmap = { close: vi.fn(), height: 600, width: 800 };
  vi.stubGlobal("createImageBitmap", vi.fn().mockResolvedValue(bitmap));
  const pixelData = new Uint8ClampedArray(800 * 600 * 4).fill(128);
  const context2d = {
    drawImage: vi.fn(),
    getImageData: vi.fn().mockReturnValue({ data: pixelData, height: 600, width: 800 }),
    rotate: vi.fn(),
    translate: vi.fn(),
  };
  vi.spyOn(HTMLCanvasElement.prototype, "getContext").mockReturnValue(
    context2d as unknown as CanvasRenderingContext2D,
  );
  vi.spyOn(HTMLCanvasElement.prototype, "toBlob").mockImplementation((callback) => {
    callback(new Blob(["fake-jpeg-bytes"], { type: "image/jpeg" }));
  });
  // Override only the statics: Next's Image still needs `new URL(...)`.
  Object.defineProperty(URL, "createObjectURL", {
    configurable: true,
    value: vi.fn().mockReturnValue("blob:mock-shot-url"),
  });
  Object.defineProperty(URL, "revokeObjectURL", {
    configurable: true,
    value: vi.fn(),
  });
}

function setOnline(value: boolean) {
  Object.defineProperty(window.navigator, "onLine", { configurable: true, value });
}

function setMediaDevices(devices: unknown) {
  Object.defineProperty(window.navigator, "mediaDevices", { configurable: true, value: devices });
}

async function openFirstPendingCapture() {
  const captureButtons = screen.getAllByRole("button", { name: "Capture" });
  fireEvent.click(captureButtons[0]!);
  await waitFor(() => expect(screen.getByText(/Angle \d of 7/)).toBeInTheDocument());
}

async function uploadPhotoFile() {
  const { container } = render(<ScanCapturePanel scanSessionId={scanSessionId} />);
  await waitFor(() => expect(screen.getByText("Front")).toBeInTheDocument());
  await openFirstPendingCapture();
  const input = container.querySelector('input[type="file"]');
  if (!input) throw new Error("file input not found");
  fireEvent.change(input, {
    target: { files: [new File(["fake-bytes"], "front.jpg", { type: "image/jpeg" })] },
  });
  await waitFor(() =>
    expect(screen.getByRole("button", { name: "Upload photo" })).toBeInTheDocument(),
  );
  return container;
}

beforeEach(() => {
  mockState();
  stubCapturePipeline();
  setOnline(true);
  Reflect.deleteProperty(window.navigator, "mediaDevices");
  Object.defineProperty(document, "visibilityState", { configurable: true, value: "prerender" });
});

describe("scan capture panel", () => {
  it("renders the guided checklist with completed angles marked", async () => {
    render(<ScanCapturePanel scanSessionId={scanSessionId} />);
    expect(screen.getByText("Loading capture session…")).toBeInTheDocument();
    await waitFor(() => expect(screen.getByText("Front")).toBeInTheDocument());
    expect(screen.getByText(/1 of 7 photos captured\./)).toBeInTheDocument();
    expect(screen.getByText("Left profile")).toBeInTheDocument();
    expect(screen.getByText("Donor — rear")).toBeInTheDocument();
    expect(screen.getByText(/All 7 angles are required/)).toBeInTheDocument();
  });

  it("shows an unavailable message when the session expired", async () => {
    mockState({ status: "expired" });
    render(<ScanCapturePanel scanSessionId={scanSessionId} />);
    await waitFor(() =>
      expect(screen.getByText("Capture session unavailable")).toBeInTheDocument(),
    );
  });

  it("shows an unavailable message when the session was revoked", async () => {
    mockState({ status: "revoked" });
    render(<ScanCapturePanel scanSessionId={scanSessionId} />);
    await waitFor(() =>
      expect(screen.getByText("Capture session unavailable")).toBeInTheDocument(),
    );
  });

  it("flips to unavailable immediately on the realtime revocation push", async () => {
    // SCAN-004/SCAN-005 — the session is alive in the state poll, but the
    // contract delivers scan.session.revoked on the scoped channel first.
    mockState({ status: "paired" });
    const clinicId = "33333333-3333-4333-8333-333333333333";
    vi.mocked(getScanRealtimeChannelAction).mockResolvedValue({
      channel: `scan.${clinicId}.${scanSessionId}`,
      clinicId,
      currentSequence: 1,
      scanSessionId,
    });
    vi.mocked(getScanRealtimeEventsAction).mockResolvedValue([
      {
        actorClass: "laptop",
        eventId: "aaaaaaaa-0000-4000-8000-000000000001",
        eventType: "scan.session.revoked",
        occurredAt: new Date().toISOString(),
        payload: { status: "revoked" },
        resourceId: scanSessionId,
        resourceType: "scan_session",
        sequence: 1,
      },
    ]);
    render(<ScanCapturePanel scanSessionId={scanSessionId} />);
    await waitFor(() =>
      expect(screen.getByText("Capture session unavailable")).toBeInTheDocument(),
    );
    // the push drove the transition without waiting on the 30s poll
    expect(vi.mocked(getScanRealtimeEventsAction)).toHaveBeenCalled();
    expect(vi.mocked(acknowledgeScanRealtimeAction)).toHaveBeenCalled();
  });

  it("offers review and finish when every angle is captured", async () => {
    mockState({
      completedSteps: [
        "front",
        "left_profile",
        "right_profile",
        "crown",
        "donor_rear",
        "donor_left",
        "donor_right",
      ],
      currentStep: "review",
    });
    render(<ScanCapturePanel scanSessionId={scanSessionId} />);
    await waitFor(() => expect(screen.getByText("Review and finish")).toBeInTheDocument());
  });
});

describe("capture permission flow (SCAN-003)", () => {
  it("starts the camera after an explicit tap when permission is granted", async () => {
    const stop = vi.fn();
    setMediaDevices({ getUserMedia: vi.fn().mockResolvedValue({ getTracks: () => [{ stop }] }) });
    vi.spyOn(HTMLMediaElement.prototype, "play").mockResolvedValue(undefined);
    render(<ScanCapturePanel scanSessionId={scanSessionId} />);
    await waitFor(() => expect(screen.getByText("Front")).toBeInTheDocument());
    await openFirstPendingCapture();
    fireEvent.click(screen.getByRole("button", { name: "Use camera" }));
    await waitFor(() =>
      expect(screen.getByRole("button", { name: "Capture photo" })).toBeInTheDocument(),
    );
    // iOS inline-playback requirements: muted + playsInline on the preview.
    const video = document.querySelector("video");
    expect(video).not.toBeNull();
    expect(video?.muted).toBe(true);
    expect(video?.hasAttribute("playsinline")).toBe(true);
  });

  it("explains the fallback when camera permission is denied", async () => {
    setMediaDevices({ getUserMedia: vi.fn().mockRejectedValue(new Error("denied")) });
    render(<ScanCapturePanel scanSessionId={scanSessionId} />);
    await waitFor(() => expect(screen.getByText("Front")).toBeInTheDocument());
    await openFirstPendingCapture();
    fireEvent.click(screen.getByRole("button", { name: "Use camera" }));
    await waitFor(() =>
      expect(screen.getByText(/Camera access was denied or is unavailable/)).toBeInTheDocument(),
    );
    expect(screen.getByRole("button", { name: "Choose photo file" })).toBeInTheDocument();
    // Denial is announced, not silently swallowed.
    expect(screen.getByRole("alert")).toBeInTheDocument();
  });

  it("explains the file fallback when the browser cannot offer a camera", async () => {
    Reflect.deleteProperty(window.navigator, "mediaDevices");
    render(<ScanCapturePanel scanSessionId={scanSessionId} />);
    await waitFor(() => expect(screen.getByText("Front")).toBeInTheDocument());
    await openFirstPendingCapture();
    fireEvent.click(screen.getByRole("button", { name: "Use camera" }));
    await waitFor(() =>
      expect(screen.getByText(/This browser cannot access the camera/)).toBeInTheDocument(),
    );
  });
});

describe("capture / local review / retake (SCAN-003)", () => {
  it("reviews a captured file photo with metrics and uploads it", async () => {
    await uploadPhotoFile();
    expect(screen.getByAltText(/preview/)).toBeInTheDocument();
    expect(screen.getByText("Sharpness")).toBeInTheDocument();
    expect(screen.getByText("Photo on this device only — not uploaded yet.")).toBeInTheDocument();
    fireEvent.click(screen.getByRole("button", { name: "Upload photo" }));
    await waitFor(() => {
      expect(uploadScanCaptureAction).toHaveBeenCalled();
    });
    // The shot was server-confirmed and the flow advanced to the next angle.
    await waitFor(() => expect(screen.getByText(/Angle 3 of 7/)).toBeInTheDocument());
  });

  it("retakes discards the local shot without uploading", async () => {
    await uploadPhotoFile();
    fireEvent.click(screen.getByRole("button", { name: "Retake" }));
    await waitFor(() =>
      expect(screen.queryByRole("button", { name: "Upload photo" })).not.toBeInTheDocument(),
    );
    expect(uploadScanCaptureAction).not.toHaveBeenCalled();
  });

  it("retries a failed upload with the same idempotency identity (MEDIA-004)", async () => {
    const seen: Array<{ assetId: string | null; idempotencyKey: string | null }> = [];
    vi.mocked(uploadScanCaptureAction).mockImplementation((formData: FormData) => {
      const assetId = formData.get("assetId");
      const idempotencyKey = formData.get("idempotencyKey");
      seen.push({
        assetId: typeof assetId === "string" ? assetId : null,
        idempotencyKey: typeof idempotencyKey === "string" ? idempotencyKey : null,
      });
      if (seen.length === 1)
        return Promise.resolve({ message: "Network failed.", ok: false as const });
      return Promise.resolve({
        assetId: seen[0]?.assetId ?? "",
        ok: true as const,
        qualityReasonCode: null,
        qualityRevision: 1,
        qualityState: "passed",
        validationStatus: "validated" as const,
      });
    });
    await uploadPhotoFile();
    fireEvent.click(screen.getByRole("button", { name: "Upload photo" }));
    await waitFor(() =>
      expect(screen.getByRole("button", { name: "Retry upload" })).toBeInTheDocument(),
    );
    fireEvent.click(screen.getByRole("button", { name: "Retry upload" }));
    await waitFor(() => {
      expect(seen).toHaveLength(2);
    });
    // The retry resumes the same logical upload: keys are stable.
    expect(seen[0]?.assetId).toBeTruthy();
    expect(seen[1]?.assetId).toBe(seen[0]?.assetId);
    expect(seen[1]?.idempotencyKey).toBe(seen[0]?.idempotencyKey);
  });

  it("reports an unreadable file instead of failing silently", async () => {
    vi.stubGlobal("createImageBitmap", vi.fn().mockRejectedValue(new Error("decode failed")));
    const { container } = render(<ScanCapturePanel scanSessionId={scanSessionId} />);
    await waitFor(() => expect(screen.getByText("Front")).toBeInTheDocument());
    await openFirstPendingCapture();
    const input = container.querySelector('input[type="file"]');
    if (!input) throw new Error("file input not found");
    fireEvent.change(input, {
      target: { files: [new File(["not-an-image"], "x.jpg", { type: "image/jpeg" })] },
    });
    await waitFor(() => expect(screen.getByText(/Could not read that photo/)).toBeInTheDocument());
  });
});

describe("offline and session liveness (SCAN-005)", () => {
  it("shows an offline banner and blocks uploads while offline", async () => {
    setOnline(false);
    render(<ScanCapturePanel scanSessionId={scanSessionId} />);
    await waitFor(() => expect(screen.getByText("You are offline")).toBeInTheDocument());
    expect(
      screen.getByText(/Nothing here is marked as saved until the server confirms/),
    ).toBeInTheDocument();
  });

  it("reacts to the offline event after mount", async () => {
    render(<ScanCapturePanel scanSessionId={scanSessionId} />);
    await waitFor(() => expect(screen.getByText("Front")).toBeInTheDocument());
    setOnline(false);
    fireEvent(window, new Event("offline"));
    await waitFor(() => expect(screen.getByText("You are offline")).toBeInTheDocument());
  });

  it("revalidates the session when the tab becomes visible again", async () => {
    Object.defineProperty(document, "visibilityState", { configurable: true, value: "visible" });
    render(<ScanCapturePanel scanSessionId={scanSessionId} />);
    await waitFor(() => expect(screen.getByText("Front")).toBeInTheDocument());
    const calls = vi.mocked(getScanCaptureStateAction).mock.calls.length;
    mockState({ status: "revoked" });
    document.dispatchEvent(new Event("visibilitychange"));
    await waitFor(() => {
      expect(vi.mocked(getScanCaptureStateAction).mock.calls.length).toBeGreaterThan(calls);
    });
    await waitFor(() =>
      expect(screen.getByText("Capture session unavailable")).toBeInTheDocument(),
    );
  });

  it("shows the pairing expiry countdown", async () => {
    mockState({ expiresAt: new Date(Date.now() + 65_000).toISOString() });
    render(<ScanCapturePanel scanSessionId={scanSessionId} />);
    await waitFor(() =>
      expect(screen.getByText(/This pairing code expires in \d\d:\d\d/)).toBeInTheDocument(),
    );
  });

  it("never renders a bare 'Saved' label for local-only state", async () => {
    const { container } = render(<ScanCapturePanel scanSessionId={scanSessionId} />);
    await waitFor(() => expect(screen.getByText("Front")).toBeInTheDocument());
    const savedLabels = within(container)
      .queryAllByText(/saved/i)
      .filter((node) => /^\s*saved\s*$/i.test(node.textContent ?? ""));
    expect(savedLabels).toHaveLength(0);
  });

  it("ends the session and wipes the device on explicit confirmation", async () => {
    render(<ScanCapturePanel scanSessionId={scanSessionId} />);
    await waitFor(() => expect(screen.getByText("Front")).toBeInTheDocument());
    fireEvent.click(screen.getByRole("button", { name: "End session & wipe this device" }));
    await waitFor(() => expect(screen.getByText("End this capture session?")).toBeInTheDocument());
    fireEvent.click(screen.getByRole("button", { name: "Yes, end session" }));
    await waitFor(() => {
      expect(revokeScanCaptureSessionAction).toHaveBeenCalledWith(scanSessionId, "DEVICE_WIPE");
    });
    await waitFor(() => expect(screen.getByText("Session ended")).toBeInTheDocument());
    expect(screen.getByText(/no photos remain on this device/)).toBeInTheDocument();
  });

  it("keeps capturing when the wipe is cancelled", async () => {
    render(<ScanCapturePanel scanSessionId={scanSessionId} />);
    await waitFor(() => expect(screen.getByText("Front")).toBeInTheDocument());
    fireEvent.click(screen.getByRole("button", { name: "End session & wipe this device" }));
    fireEvent.click(screen.getByRole("button", { name: "Keep capturing" }));
    await waitFor(() =>
      expect(screen.queryByText("End this capture session?")).not.toBeInTheDocument(),
    );
    expect(revokeScanCaptureSessionAction).not.toHaveBeenCalled();
  });

  it("warns before unloading with a local-only shot", async () => {
    await uploadPhotoFile();
    const event = new Event("beforeunload", { cancelable: true });
    const notCancelled = window.dispatchEvent(event);
    expect(notCancelled).toBe(false);
    expect(event.defaultPrevented).toBe(true);
  });
});

describe("countdown and status helpers", () => {
  it("formats the expiry countdown", () => {
    expect(formatCaptureCountdown(90_000)).toBe("01:30");
    expect(formatCaptureCountdown(5_000)).toBe("00:05");
    expect(formatCaptureCountdown(0)).toBe("expired");
    expect(formatCaptureCountdown(-1)).toBe("expired");
  });

  it("labels upload states without ever saying bare 'Saved'", () => {
    const localOnline = shotUploadStatusLabel("local", true);
    const localOffline = shotUploadStatusLabel("local", false);
    const uploading = shotUploadStatusLabel("uploading", true);
    const failedOnline = shotUploadStatusLabel("failed", true);
    const failedOffline = shotUploadStatusLabel("failed", false);
    for (const label of [localOnline, localOffline, uploading, failedOnline, failedOffline]) {
      expect(label).not.toMatch(/(^|\s)Saved(\s|$)/);
    }
    // Local-only states are explicit that the photo is not on the server.
    for (const label of [localOnline, localOffline, failedOnline, failedOffline]) {
      expect(label.toLowerCase()).toContain("device only");
    }
    expect(uploading).toContain("server confirmation");
    expect(failedOnline).toContain("not saved on the server");
  });
});

describe("capture accessibility (SCAN-003/006 a11y pass)", () => {
  it("announces progress and errors through live regions", async () => {
    render(<ScanCapturePanel scanSessionId={scanSessionId} />);
    await waitFor(() => expect(screen.getByText("Front")).toBeInTheDocument());
    const hub = screen.getByText(/1 of 7 photos captured\./).closest("div");
    expect(hub).toHaveAttribute("aria-live", "polite");
  });

  it("gives every control an accessible name", async () => {
    render(<ScanCapturePanel scanSessionId={scanSessionId} />);
    await waitFor(() => expect(screen.getByText("Front")).toBeInTheDocument());
    const buttons = screen.getAllByRole("button");
    expect(buttons.length).toBeGreaterThan(0);
    for (const button of buttons) {
      expect(button.textContent?.trim().length).toBeGreaterThan(0);
    }
    expect(screen.getByRole("heading", { name: "Guided scalp capture" })).toBeInTheDocument();
  });
});
