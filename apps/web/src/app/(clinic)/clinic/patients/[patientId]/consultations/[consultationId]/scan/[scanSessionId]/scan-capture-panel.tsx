"use client";

import Image from "next/image";
import { useCallback, useEffect, useRef, useState } from "react";

import { Button, InlineMessage, Section } from "@graftvision/ui";

import {
  analyzePixels,
  precheckMetrics,
  precheckReasonLabel,
  readJpegOrientation,
  type ScanImageMetrics,
} from "../../../../../../../../../lib/scan-image-metrics";
import {
  createOutboxPollingTransport,
  createScanRealtimeSubscription,
} from "../../../../../../../../../lib/scan-realtime";

import {
  acknowledgeScanRealtimeAction,
  getScanCaptureCompletionAction,
  getScanCapturePreviewUrlAction,
  getScanCaptureQualityAction,
  getScanCaptureStateAction,
  getScanRealtimeChannelAction,
  getScanRealtimeEventsAction,
  recordScanCaptureStepAction,
  revokeScanCaptureSessionAction,
  uploadScanCaptureAction,
  type ScanCaptureCompletionView,
  type ScanCaptureStateResult,
} from "./scan-capture-actions";

const ANGLES = [
  {
    hint: "Face the camera directly. Keep the forehead, both ears and chin inside the frame.",
    id: "front",
    label: "Front",
  },
  {
    hint: "Turn your head fully to your left. The left side of the scalp faces the camera.",
    id: "left_profile",
    label: "Left profile",
  },
  {
    hint: "Turn your head fully to your right. The right side of the scalp faces the camera.",
    id: "right_profile",
    label: "Right profile",
  },
  {
    hint: "Tilt your head forward so the crown points at the camera.",
    id: "crown",
    label: "Crown",
  },
  {
    hint: "Turn around. The back of the head (donor zone) faces the camera.",
    id: "donor_rear",
    label: "Donor — rear",
  },
  {
    hint: "Left rear three-quarter view of the donor zone.",
    id: "donor_left",
    label: "Donor — left",
  },
  {
    hint: "Right rear three-quarter view of the donor zone.",
    id: "donor_right",
    label: "Donor — right",
  },
] as const;

type AngleId = (typeof ANGLES)[number]["id"];
type Screen = "boot" | "hub" | "capture" | "review" | "done" | "unavailable" | "wiped";

/**
 * SCAN-005: per UX-OFFLINE-001 the words "saved" must never mean local-only
 * without qualification. The shot lifecycle on the device is:
 * local (on this device only) → uploading → confirmed (server acknowledged).
 */
export type ShotUploadState = "local" | "uploading" | "failed";

export function formatCaptureCountdown(remainingMs: number): string {
  if (remainingMs <= 0) return "expired";
  const totalSeconds = Math.floor(remainingMs / 1000);
  const minutes = Math.floor(totalSeconds / 60);
  const seconds = totalSeconds % 60;
  return `${String(minutes).padStart(2, "0")}:${String(seconds).padStart(2, "0")}`;
}

export function shotUploadStatusLabel(state: ShotUploadState, online: boolean): string {
  if (state === "uploading") return "Uploading… waiting for server confirmation.";
  if (state === "failed")
    return online
      ? "Upload failed. The photo is on this device only — not saved on the server. Try again."
      : "Upload failed. The photo is on this device only — not saved on the server.";
  return online
    ? "Photo on this device only — not uploaded yet."
    : "Offline. Photo stays on this device only until you reconnect.";
}

interface LocalShot {
  readonly blob: Blob;
  readonly height: number;
  readonly metrics: ScanImageMetrics;
  readonly precheck: { readonly ok: boolean; readonly reasonCode: string | null };
  readonly url: string;
  readonly width: number;
}

interface AngleQuality {
  readonly assetId: string | null;
  readonly qualityState: string | null;
  readonly reasonCode: string | null;
}

const QUALITY_LABELS: Record<string, string> = {
  IMAGE_TOO_BLURRY: "Too blurry",
  IMAGE_TOO_BRIGHT: "Too bright",
  IMAGE_TOO_DARK: "Too dark",
  IMAGE_TOO_SMALL: "Too small",
  INVALID_ORIENTATION: "Wrong orientation",
  HEAD_OUT_OF_FRAME: "Head out of frame",
  SUBJECT_TOO_CLOSE: "Too close",
  SUBJECT_TOO_FAR: "Too far",
  DUPLICATE_ANGLE_IMAGE: "Duplicate photo",
  ANGLE_MISMATCH: "Wrong angle",
  ASSET_REPLACED: "Replaced",
  QUALITY_CHECK_FAILED: "Check failed",
};

function qualityLabel(state: string | null, reason: string | null): string {
  if (state === "passed") return "Passed";
  if (state === "warning")
    return `Warning — ${reason ? (QUALITY_LABELS[reason] ?? reason) : "review"}`;
  if (state === "retake_required")
    return `Retake needed — ${reason ? (QUALITY_LABELS[reason] ?? reason) : "quality"}`;
  if (state === "doctor_overridden") return "Doctor accepted";
  return "Pending validation";
}

/** MEDIA-003 — human label for the finalisation verdict on a captured view. */
function validationLabel(view: ScanCaptureCompletionView | undefined): string | null {
  if (!view || !view.assetId) return null;
  if (view.validationStatus === "validated") return "validated";
  if (view.validationStatus === "quarantined") return "held for review (duplicate)";
  if (view.validationStatus === "rejected") return "rejected — retake needed";
  return "validating…";
}

function canvasToBlob(canvas: HTMLCanvasElement): Promise<Blob | null> {
  return new Promise((resolve) => {
    canvas.toBlob(
      (blob) => {
        resolve(blob);
      },
      "image/jpeg",
      0.92,
    );
  });
}

async function drawNormalized(
  source: CanvasImageSource,
  sourceWidth: number,
  sourceHeight: number,
  orientation: number,
): Promise<{ blob: Blob; canvas: HTMLCanvasElement } | null> {
  const maxEdge = 2048;
  const scale = Math.min(1, maxEdge / Math.max(sourceWidth, sourceHeight));
  const width = Math.max(1, Math.round(sourceWidth * scale));
  const height = Math.max(1, Math.round(sourceHeight * scale));
  const swap = orientation === 6 || orientation === 8;
  const canvas = document.createElement("canvas");
  canvas.width = swap ? height : width;
  canvas.height = swap ? width : height;
  const context = canvas.getContext("2d");
  if (!context) return null;
  if (orientation === 3) {
    context.translate(canvas.width, canvas.height);
    context.rotate(Math.PI);
  } else if (orientation === 6) {
    context.translate(canvas.width, 0);
    context.rotate(Math.PI / 2);
  } else if (orientation === 8) {
    context.translate(0, canvas.height);
    context.rotate(-Math.PI / 2);
  }
  context.drawImage(source, 0, 0, width, height);
  const blob = await canvasToBlob(canvas);
  if (!blob) return null;
  return { blob, canvas };
}

async function normalizeFile(file: File): Promise<LocalShot | null> {
  const buffer = await file.arrayBuffer();
  const orientation = file.type === "image/jpeg" ? readJpegOrientation(new Uint8Array(buffer)) : 1;
  let bitmap: ImageBitmap;
  try {
    bitmap = await createImageBitmap(new Blob([buffer], { type: file.type }));
  } catch {
    return null;
  }
  try {
    const drawn = await drawNormalized(bitmap, bitmap.width, bitmap.height, orientation);
    if (!drawn) return null;
    const context = drawn.canvas.getContext("2d");
    if (!context) return null;
    const imageData = context.getImageData(0, 0, drawn.canvas.width, drawn.canvas.height);
    const metrics = analyzePixels({
      data: imageData.data,
      height: imageData.height,
      width: imageData.width,
    });
    const precheck = precheckMetrics(metrics);
    return {
      blob: drawn.blob,
      height: drawn.canvas.height,
      metrics,
      precheck,
      url: URL.createObjectURL(drawn.blob),
      width: drawn.canvas.width,
    };
  } finally {
    bitmap.close();
  }
}

export function ScanCapturePanel({ scanSessionId }: { readonly scanSessionId: string }) {
  const [screen, setScreen] = useState<Screen>("boot");
  const [captureState, setCaptureState] = useState<ScanCaptureStateResult | null>(null);
  const [qualities, setQualities] = useState<Readonly<Record<string, AngleQuality>>>({});
  // MEDIA-003 — required-view completion: per-view validation status.
  const [completion, setCompletion] = useState<Readonly<Record<string, ScanCaptureCompletionView>>>(
    {},
  );
  const [activeAngle, setActiveAngle] = useState<AngleId>("front");
  const [camera, setCamera] = useState<"denied" | "idle" | "live" | "requesting">("idle");
  const [shot, setShot] = useState<LocalShot | null>(null);
  const [shotState, setShotState] = useState<ShotUploadState>("local");
  const [online, setOnline] = useState(() =>
    typeof navigator === "undefined" ? true : navigator.onLine,
  );
  const [now, setNow] = useState(() => Date.now());
  const [uploading, setUploading] = useState(false);
  const [finishing, setFinishing] = useState(false);
  const [wiping, setWiping] = useState(false);
  const [confirmWipe, setConfirmWipe] = useState(false);
  const [previews, setPreviews] = useState<Readonly<Record<string, string>>>({});
  const [notice, setNotice] = useState<string | null>(null);
  const [error, setError] = useState<string | null>(null);
  const videoRef = useRef<HTMLVideoElement | null>(null);
  // MEDIA-004 — the idempotent retry identity for the in-flight upload.
  // Retries reuse the same assetId + idempotencyKey so the server reconciles
  // instead of duplicating; cleared on success or discard.
  const attemptKeysRef = useRef<{ assetId: string; idempotencyKey: string } | null>(null);
  const streamRef = useRef<MediaStream | null>(null);
  const fileRef = useRef<HTMLInputElement | null>(null);

  const stopCamera = useCallback(() => {
    streamRef.current?.getTracks().forEach((track) => {
      track.stop();
    });
    streamRef.current = null;
    if (videoRef.current) videoRef.current.srcObject = null;
    setCamera("idle");
  }, []);

  // SCAN-005 — shared-device local cleanup: stop camera tracks and release
  // every local object URL (pending shot + review previews) so no capture
  // residue stays on the device after wipe, expiry or unmount.
  const cleanupLocal = useCallback(() => {
    stopCamera();
    setShot((current) => {
      if (current) URL.revokeObjectURL(current.url);
      return null;
    });
    setPreviews((current) => {
      for (const url of Object.values(current)) URL.revokeObjectURL(url);
      return {};
    });
    setShotState("local");
  }, [stopCamera]);

  const refresh = useCallback(async () => {
    const [state, qualityRows, completionRows] = await Promise.all([
      getScanCaptureStateAction(scanSessionId),
      getScanCaptureQualityAction(scanSessionId),
      getScanCaptureCompletionAction(scanSessionId),
    ]);
    if (!state || state.status === "expired" || state.status === "revoked") {
      // SCAN-005 — expiry/revocation takes effect immediately on the device:
      // stop the camera and release all local capture data, then land on the
      // neutral unavailable screen (no patient content is shown here).
      cleanupLocal();
      setScreen("unavailable");
      return;
    }
    setCaptureState(state);
    const map: Record<string, AngleQuality> = {};
    for (const row of qualityRows) {
      map[row.captureStep] = {
        assetId: row.assetId,
        qualityState: row.qualityState,
        reasonCode: row.reasonCode,
      };
    }
    setQualities(map);
    const completionMap: Record<string, ScanCaptureCompletionView> = {};
    for (const row of completionRows) {
      completionMap[row.captureStep] = row;
    }
    setCompletion(completionMap);
    if (state.captureStatus === "capture_complete") {
      setScreen("done");
      return;
    }
    setScreen((current) => (current === "boot" ? "hub" : current));
  }, [cleanupLocal, scanSessionId]);

  useEffect(() => {
    const load = async () => {
      await refresh();
    };
    void load();
  }, [refresh]);

  useEffect(() => stopCamera, [stopCamera]);

  // SCAN-005 — release local capture residue when the screen unmounts.
  useEffect(() => {
    return () => {
      cleanupLocal();
    };
  }, [cleanupLocal]);

  // SCAN-005 — connectivity: track online/offline so the UI can state
  // truthfully whether a photo is local-only or server-confirmed.
  useEffect(() => {
    const handleOnline = () => {
      setOnline(true);
    };
    const handleOffline = () => {
      setOnline(false);
    };
    window.addEventListener("online", handleOnline);
    window.addEventListener("offline", handleOffline);
    return () => {
      window.removeEventListener("online", handleOnline);
      window.removeEventListener("offline", handleOffline);
    };
  }, []);

  // SCAN-005 — session liveness revalidation: poll server state every 30s and
  // on tab refocus / reconnect, so a laptop-side revoke or an expiry takes
  // effect on this screen promptly and triggers local cleanup. The SCAN-004
  // realtime contract delivers the push below; this poll stays as the
  // authorised-recovery fallback for missed pushes.
  useEffect(() => {
    const interval = window.setInterval(() => {
      void refresh();
    }, 30_000);
    const handleVisibility = () => {
      if (document.visibilityState === "visible") void refresh();
    };
    const handleReconnect = () => {
      void refresh();
    };
    document.addEventListener("visibilitychange", handleVisibility);
    window.addEventListener("online", handleReconnect);
    return () => {
      window.clearInterval(interval);
      document.removeEventListener("visibilitychange", handleVisibility);
      window.removeEventListener("online", handleReconnect);
    };
  }, [refresh]);

  // SCAN-004/SCAN-005 — realtime subscription on the exact scoped session
  // channel (authorised at join; the client never guesses the channel). The
  // outbox polling transport preserves every contract guarantee until the
  // managed Realtime transport is enabled. Session lifecycle events take
  // effect immediately (cleanup + unavailable screen); capture events
  // refresh the state; sequence gaps trigger the authorised refresh.
  useEffect(() => {
    let subscription: { unsubscribe: () => void } | null = null;
    let cancelled = false;
    const start = async () => {
      const channel = await getScanRealtimeChannelAction(scanSessionId);
      if (cancelled || !channel) return;
      const transport = createOutboxPollingTransport({
        clinicId: channel.clinicId,
        fetchEvents: (fromSequence) => getScanRealtimeEventsAction(scanSessionId, fromSequence),
        pollIntervalMs: 10_000,
        scanSessionId: channel.scanSessionId,
      });
      subscription = createScanRealtimeSubscription({
        acknowledge: async ({ connectionId, lastSeenSequence }) => {
          const ack = await acknowledgeScanRealtimeAction(
            scanSessionId,
            "device",
            connectionId,
            lastSeenSequence,
          );
          if (!ack) throw new Error("SCAN_REALTIME_ACK_FAILED");
          return {
            acknowledgedAt: new Date().toISOString(),
            clinicId: channel.clinicId,
            connectionId,
            currentSequence: ack.currentSequence,
            deviceRole: "device" as const,
            lastSeenSequence: ack.acknowledgedSequence,
            scanSessionId: channel.scanSessionId,
          };
        },
        channel: channel.channel,
        clinicId: channel.clinicId,
        deviceRole: "device",
        onEvent: (event) => {
          if (
            event.eventType === "scan.session.revoked" ||
            event.eventType === "scan.session.expired"
          ) {
            cleanupLocal();
            setScreen("unavailable");
            return;
          }
          void refresh();
        },
        onGap: () => {
          // Transport loss: reconcile against the authoritative server state.
          void refresh();
        },
        scanSessionId: channel.scanSessionId,
        transport,
      });
    };
    void start();
    return () => {
      cancelled = true;
      subscription?.unsubscribe();
    };
  }, [cleanupLocal, refresh, scanSessionId]);

  // SCAN-005 — expiry countdown tick (1s) so the "pairing expires in" label
  // stays honest without a server round-trip.
  useEffect(() => {
    const interval = window.setInterval(() => {
      setNow(Date.now());
    }, 1000);
    return () => {
      window.clearInterval(interval);
    };
  }, []);

  // SCAN-005 — warn before losing a local-only shot on navigation (confirmed
  // server work is never at risk; only the un-uploaded device photo is).
  useEffect(() => {
    if (!shot) return undefined;
    const handleBeforeUnload = (event: BeforeUnloadEvent) => {
      event.preventDefault();
    };
    window.addEventListener("beforeunload", handleBeforeUnload);
    return () => {
      window.removeEventListener("beforeunload", handleBeforeUnload);
    };
  }, [shot]);

  // SCAN-005 — end the session from this device and wipe local capture data.
  const wipeSession = useCallback(async () => {
    if (wiping) return;
    setWiping(true);
    setError(null);
    try {
      const result = await revokeScanCaptureSessionAction(scanSessionId, "DEVICE_WIPE");
      if (!result.ok) {
        setError(result.message);
        return;
      }
      cleanupLocal();
      setConfirmWipe(false);
      setScreen("wiped");
    } finally {
      setWiping(false);
    }
  }, [cleanupLocal, scanSessionId, wiping]);

  const startCamera = useCallback(async () => {
    if (!navigator.mediaDevices?.getUserMedia) {
      // SCAN-003 — explicit, non-technical message when the browser cannot
      // offer a camera at all (in-app webviews, old browsers): the file
      // fallback is the primary path, not a second-class one.
      setCamera("denied");
      setError(
        "This browser cannot access the camera. You can still complete every angle by choosing a photo file.",
      );
      return;
    }
    setCamera("requesting");
    setError(null);
    try {
      const stream = await navigator.mediaDevices.getUserMedia({
        audio: false,
        video: { facingMode: "environment", height: { ideal: 1920 }, width: { ideal: 1080 } },
      });
      streamRef.current = stream;
      if (videoRef.current) {
        videoRef.current.srcObject = stream;
        await videoRef.current.play().catch(() => undefined);
      }
      setCamera("live");
    } catch {
      // SCAN-003 — camera permission is requested only after an explicit tap
      // (privacy: never auto-prompt). A denial keeps the file fallback and
      // explains how to re-allow it, instead of dead-ending the capture.
      setCamera("denied");
      setError(
        "Camera access was denied or is unavailable. Open your browser's site settings to re-allow the camera, or choose a photo file instead.",
      );
    }
  }, []);

  const openCapture = useCallback((angle: AngleId) => {
    setActiveAngle(angle);
    setShot(null);
    setShotState("local");
    setNotice(null);
    setError(null);
    setScreen("capture");
  }, []);

  const discardShot = useCallback(() => {
    // MEDIA-004 — discarding the local shot abandons its retry identity too:
    // a fresh capture starts a fresh idempotent upload.
    attemptKeysRef.current = null;
    setShot((current) => {
      if (current) URL.revokeObjectURL(current.url);
      return null;
    });
    setShotState("local");
  }, []);

  const captureFromCamera = useCallback(async () => {
    const video = videoRef.current;
    if (!video || video.videoWidth < 1) {
      setError("Camera is not ready yet.");
      return;
    }
    const canvas = document.createElement("canvas");
    canvas.width = video.videoWidth;
    canvas.height = video.videoHeight;
    const context = canvas.getContext("2d");
    if (!context) return;
    context.drawImage(video, 0, 0);
    const blob = await canvasToBlob(canvas);
    if (!blob) {
      setError("Could not capture the photo.");
      return;
    }
    const normalized = await normalizeFile(new File([blob], "capture.jpg", { type: "image/jpeg" }));
    if (!normalized) {
      setError("Could not process the photo.");
      return;
    }
    discardShot();
    setShot(normalized);
  }, [discardShot]);

  const captureFromFile = useCallback(
    async (file: File) => {
      const normalized = await normalizeFile(file);
      if (!normalized) {
        setError("Could not read that photo. Use a JPEG, PNG or WebP image.");
        return;
      }
      discardShot();
      setShot(normalized);
    },
    [discardShot],
  );

  const uploadShot = useCallback(async () => {
    if (!shot || !captureState || uploading) return;
    // SCAN-005 — no false "Saved": an upload is only confirmed when the
    // server acknowledges it. Offline, the photo stays local-only.
    if (!online) {
      setError("You are offline. The photo stays on this device only until you reconnect.");
      return;
    }
    setUploading(true);
    setShotState("uploading");
    setError(null);
    // MEDIA-004 — retries reuse the original keys so the server can resume
    // the same logical upload (reconcile by idempotency key).
    if (!attemptKeysRef.current) {
      attemptKeysRef.current = {
        assetId: crypto.randomUUID(),
        idempotencyKey: crypto.randomUUID(),
      };
    }
    const { assetId, idempotencyKey } = attemptKeysRef.current;
    try {
      const formData = new FormData();
      formData.set("file", new File([shot.blob], `${activeAngle}.jpg`, { type: "image/jpeg" }));
      formData.set("scanSessionId", scanSessionId);
      formData.set("step", activeAngle);
      formData.set("assetId", assetId);
      formData.set("idempotencyKey", idempotencyKey);
      formData.set("captureRevision", String(captureState.captureRevision));
      formData.set("mimeType", "image/jpeg");
      formData.set(
        "technicalMetrics",
        JSON.stringify({
          blurVariance: shot.metrics.blurVariance,
          brightness: shot.metrics.brightness,
          framingCoverage: shot.metrics.framingCoverage,
        }),
      );
      const result = await uploadScanCaptureAction(formData);
      if (!result.ok) {
        setShotState("failed");
        setError(result.message);
        return;
      }
      const stepResult = await recordScanCaptureStepAction(
        scanSessionId,
        activeAngle,
        result.qualityState === "retake_required" ? "retake" : "complete",
        captureState.captureRevision,
      );
      if (!stepResult.ok) {
        setError(stepResult.message);
        return;
      }
      const preview = await getScanCapturePreviewUrlAction(scanSessionId, result.assetId);
      if (preview) setPreviews((current) => ({ ...current, [activeAngle]: preview.url }));
      await refresh();
      discardShot();
      if (result.qualityState === "retake_required") {
        setNotice(
          `Photo uploaded but flagged: ${QUALITY_LABELS[result.qualityReasonCode ?? ""] ?? result.qualityReasonCode ?? "quality"}. Take it again.`,
        );
        return;
      }
      const next = ANGLES.find(
        (angle) =>
          angle.id !== activeAngle &&
          !(captureState.completedSteps.includes(angle.id) || angle.id === activeAngle),
      );
      setNotice(
        result.validationStatus === "quarantined"
          ? "Photo held for review — it matches an earlier capture and is quarantined as a duplicate. The doctor will decide."
          : result.qualityState === "warning"
            ? `Uploaded with a warning (${QUALITY_LABELS[result.qualityReasonCode ?? ""] ?? "check framing"}). A doctor will review it.`
            : "Photo uploaded and validated.",
      );
      if (next) {
        openCapture(next.id);
      } else {
        setScreen("review");
      }
    } finally {
      setUploading(false);
    }
  }, [
    activeAngle,
    captureState,
    discardShot,
    online,
    openCapture,
    refresh,
    scanSessionId,
    shot,
    uploading,
  ]);

  const finishCapture = useCallback(async () => {
    if (!captureState || finishing) return;
    setFinishing(true);
    setError(null);
    try {
      const result = await recordScanCaptureStepAction(
        scanSessionId,
        "review",
        "complete",
        captureState.captureRevision,
      );
      if (!result.ok) {
        setError(result.message);
        return;
      }
      await refresh();
      setScreen("done");
    } finally {
      setFinishing(false);
    }
  }, [captureState, finishing, refresh, scanSessionId]);

  const loadPreview = useCallback(
    async (angle: AngleId) => {
      const assetId = qualities[angle]?.assetId;
      if (!assetId || previews[angle]) return;
      const preview = await getScanCapturePreviewUrlAction(scanSessionId, assetId);
      if (preview) setPreviews((current) => ({ ...current, [angle]: preview.url }));
    },
    [previews, qualities, scanSessionId],
  );

  const completedCount = ANGLES.filter((angle) =>
    captureState?.completedSteps.includes(angle.id),
  ).length;
  const activeAngleMeta = ANGLES.find((angle) => angle.id === activeAngle);
  const expiryLabel = captureState
    ? formatCaptureCountdown(new Date(captureState.expiresAt).getTime() - now)
    : null;

  return (
    <div className="gv-capture">
      <Section heading="Guided scalp capture">
        {screen === "boot" ? <p aria-live="polite">Loading capture session…</p> : null}
        {screen === "unavailable" ? (
          <InlineMessage title="Capture session unavailable" variant="error">
            This pairing code has expired or was revoked. Ask the front desk to generate a new
            pairing code from the consultation screen.
          </InlineMessage>
        ) : null}

        {/* SCAN-005 — post-wipe confirmation: neutral, patient-free, and
            explicit that the device holds no capture data anymore. */}
        {screen === "wiped" ? (
          <InlineMessage announce title="Session ended" variant="success">
            The capture session was revoked and this device was wiped: the camera is off and no
            photos remain on this device. Photos already uploaded and confirmed are kept on the
            server and visible on the consultation screen.
          </InlineMessage>
        ) : null}

        {screen === "hub" ? (
          <div aria-live="polite">
            {/* SCAN-005 — truthful connectivity state; never imply "saved" while local-only. */}
            {!online ? (
              <InlineMessage announce title="You are offline" variant="warning">
                New photos will stay on this device only until you reconnect. Nothing here is marked
                as saved until the server confirms the upload.
              </InlineMessage>
            ) : null}
            <p>
              {`${completedCount} of ${ANGLES.length} photos captured. All ${ANGLES.length} angles are required — there are no optional angles in this protocol.`}
            </p>
            {expiryLabel && expiryLabel !== "expired" ? (
              <p className="gv-capture__expiry" role="status">
                This pairing code expires in {expiryLabel}. Confirmed uploads are safe; finish
                capturing before it expires.
              </p>
            ) : null}
            <ol className="gv-capture__checklist">
              {ANGLES.map((angle) => {
                const done = captureState?.completedSteps.includes(angle.id);
                const quality = qualities[angle.id];
                const validated = validationLabel(completion[angle.id]);
                return (
                  <li className="gv-capture__checklist-item" key={angle.id}>
                    <div>
                      <strong>{angle.label}</strong>
                      <span className="gv-capture__status">
                        {done
                          ? ` · ${qualityLabel(quality?.qualityState ?? null, quality?.reasonCode ?? null)}${validated ? ` · ${validated}` : ""}`
                          : " · pending"}
                      </span>
                    </div>
                    <Button
                      onClick={() => {
                        openCapture(angle.id);
                      }}
                      type="button"
                      variant={done ? "quiet" : "primary"}
                    >
                      {done ? "Re-capture" : "Capture"}
                    </Button>
                  </li>
                );
              })}
            </ol>
            {completedCount === ANGLES.length ? (
              <Button
                onClick={() => {
                  setScreen("review");
                }}
                type="button"
                variant="primary"
              >
                Review and finish
              </Button>
            ) : null}
            {/* SCAN-005 — device wipe for shared devices: ends the session
                server-side and clears every local capture artifact. */}
            <div className="gv-capture__actions">
              {!confirmWipe ? (
                <Button
                  onClick={() => {
                    setConfirmWipe(true);
                  }}
                  type="button"
                  variant="quiet"
                >
                  End session &amp; wipe this device
                </Button>
              ) : (
                <InlineMessage announce title="End this capture session?" variant="warning">
                  The session will be revoked and every photo still on this device will be
                  discarded. Photos already uploaded and confirmed are kept on the server.
                  <div className="gv-capture__actions">
                    <Button
                      disabled={wiping}
                      onClick={() => {
                        void wipeSession();
                      }}
                      type="button"
                      variant="primary"
                    >
                      {wiping ? "Ending…" : "Yes, end session"}
                    </Button>
                    <Button
                      disabled={wiping}
                      onClick={() => {
                        setConfirmWipe(false);
                      }}
                      type="button"
                      variant="secondary"
                    >
                      Keep capturing
                    </Button>
                  </div>
                </InlineMessage>
              )}
            </div>
          </div>
        ) : null}

        {screen === "capture" && activeAngleMeta ? (
          <div aria-live="polite" className="gv-capture__stage">
            <p className="gv-capture__progress">
              Angle {ANGLES.findIndex((a) => a.id === activeAngle) + 1} of {ANGLES.length} —{" "}
              {activeAngleMeta.label}
            </p>
            <p className="gv-capture__hint">{activeAngleMeta.hint}</p>
            {!online ? (
              <InlineMessage announce title="You are offline" variant="warning">
                You can still take the photo — it will stay on this device only until you reconnect.
                Nothing is marked as saved until the server confirms the upload.
              </InlineMessage>
            ) : null}
            {expiryLabel && expiryLabel !== "expired" ? (
              <p className="gv-capture__expiry" role="status">
                Pairing expires in {expiryLabel}.
              </p>
            ) : null}

            {camera === "idle" || camera === "requesting" ? (
              <div className="gv-capture__actions">
                <Button
                  disabled={camera === "requesting"}
                  onClick={() => {
                    void startCamera();
                  }}
                  type="button"
                  variant="primary"
                >
                  {camera === "requesting" ? "Requesting camera…" : "Use camera"}
                </Button>
                <Button onClick={() => fileRef.current?.click()} type="button" variant="secondary">
                  Upload photo file
                </Button>
              </div>
            ) : null}

            {camera === "live" && !shot ? (
              <div className="gv-capture__camera">
                <video autoPlay className="gv-capture__video" muted playsInline ref={videoRef} />
                <div className="gv-capture__actions">
                  <Button
                    onClick={() => {
                      void captureFromCamera();
                    }}
                    type="button"
                    variant="primary"
                  >
                    Capture photo
                  </Button>
                  <Button
                    onClick={() => fileRef.current?.click()}
                    type="button"
                    variant="secondary"
                  >
                    Use file instead
                  </Button>
                </div>
              </div>
            ) : null}

            {camera === "denied" && !shot ? (
              <div className="gv-capture__actions">
                <Button onClick={() => fileRef.current?.click()} type="button" variant="primary">
                  Choose photo file
                </Button>
              </div>
            ) : null}

            <input
              accept="image/jpeg,image/png,image/webp"
              hidden
              onChange={(event) => {
                const file = event.target.files?.[0];
                if (file) void captureFromFile(file);
                event.target.value = "";
              }}
              ref={fileRef}
              type="file"
            />

            {shot ? (
              <div className="gv-capture__review">
                <Image
                  alt={`${activeAngleMeta.label} preview`}
                  className="gv-capture__preview"
                  height={shot.height}
                  src={shot.url}
                  unoptimized
                  width={shot.width}
                />
                <dl className="gv-capture__metrics">
                  <div>
                    <dt>Sharpness</dt>
                    <dd>{Math.round(shot.metrics.blurVariance)}</dd>
                  </div>
                  <div>
                    <dt>Brightness</dt>
                    <dd>{Math.round(shot.metrics.brightness)}</dd>
                  </div>
                  <div>
                    <dt>Framing</dt>
                    <dd>{Math.round(shot.metrics.framingCoverage * 100)}%</dd>
                  </div>
                  <div>
                    <dt>Size</dt>
                    <dd>
                      {shot.width}×{shot.height}
                    </dd>
                  </div>
                </dl>
                <p
                  className={
                    shot.precheck.ok
                      ? "gv-capture__precheck gv-capture__precheck--ok"
                      : "gv-capture__precheck gv-capture__precheck--bad"
                  }
                >
                  {precheckReasonLabel(shot.precheck.reasonCode)}
                </p>
                {/* SCAN-005 — local/pending/confirmed state per UX-OFFLINE-001. */}
                <p className="gv-capture__shotstate" role="status">
                  {shotUploadStatusLabel(shotState, online)}
                </p>
                <div className="gv-capture__actions">
                  <Button
                    disabled={uploading || !online}
                    onClick={() => {
                      void uploadShot();
                    }}
                    type="button"
                    variant="primary"
                  >
                    {/* MEDIA-004 — truthful sync: a failed upload offers a retry
                        of the same idempotent upload, not a fresh one. */}
                    {uploading
                      ? "Uploading…"
                      : shotState === "failed"
                        ? "Retry upload"
                        : "Upload photo"}
                  </Button>
                  <Button
                    disabled={uploading}
                    onClick={discardShot}
                    type="button"
                    variant="secondary"
                  >
                    Retake
                  </Button>
                </div>
              </div>
            ) : null}

            <div className="gv-capture__actions">
              <Button
                onClick={() => {
                  stopCamera();
                  discardShot();
                  setScreen("hub");
                }}
                type="button"
                variant="quiet"
              >
                Back to checklist
              </Button>
            </div>
          </div>
        ) : null}

        {screen === "review" ? (
          <div aria-live="polite">
            <p>All {ANGLES.length} angles captured. Review each photo, then finish.</p>
            <div className="gv-capture__grid">
              {ANGLES.map((angle) => {
                const quality = qualities[angle.id];
                // MEDIA-003/004 — each review card links the clinical view to
                // its validation verdict; rejected views need a retake.
                const validated = validationLabel(completion[angle.id]);
                return (
                  <article className="gv-capture__card" key={angle.id}>
                    <h3>{angle.label}</h3>
                    {previews[angle.id] ? (
                      <Image
                        alt={`${angle.label} upload`}
                        className="gv-capture__thumb"
                        height={400}
                        src={previews[angle.id] ?? ""}
                        unoptimized
                        width={400}
                      />
                    ) : (
                      <Button
                        onClick={() => {
                          void loadPreview(angle.id);
                        }}
                        type="button"
                        variant="quiet"
                      >
                        Load preview
                      </Button>
                    )}
                    <p>
                      {qualityLabel(quality?.qualityState ?? null, quality?.reasonCode ?? null)}
                      {validated ? ` · ${validated}` : ""}
                    </p>
                    <Button
                      onClick={() => {
                        openCapture(angle.id);
                      }}
                      type="button"
                      variant="secondary"
                    >
                      Re-capture
                    </Button>
                  </article>
                );
              })}
            </div>
            <div className="gv-capture__actions">
              <Button
                disabled={finishing}
                onClick={() => {
                  void finishCapture();
                }}
                type="button"
                variant="primary"
              >
                {finishing ? "Finishing…" : "Finish capture"}
              </Button>
              <Button
                onClick={() => {
                  setScreen("hub");
                }}
                type="button"
                variant="quiet"
              >
                Back to checklist
              </Button>
            </div>
          </div>
        ) : null}

        {screen === "done" ? (
          <InlineMessage announce title="Capture complete" variant="success">
            All photos are uploaded and validated. The doctor can now review them on the
            consultation screen and send the package to the analyzer.
          </InlineMessage>
        ) : null}

        {notice ? (
          <InlineMessage announce title="Capture" variant="information">
            {notice}
          </InlineMessage>
        ) : null}
        {error ? (
          <InlineMessage announce title="Capture" variant="error">
            {error}
          </InlineMessage>
        ) : null}
      </Section>
    </div>
  );
}
