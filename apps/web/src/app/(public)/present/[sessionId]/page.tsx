import { notFound } from "next/navigation";

import { PresentationDisplayScreen } from "./presentation-display-screen";

/**
 * PRESENT-003 — patient-facing presentation display page.
 *
 * Public by design: the shared display in the consultation room holds no
 * clinic login. It is token-authenticated through POST
 * /api/present/[sessionId] and renders only the patient-safe view model.
 * Nothing is prefetched server-side, so no patient content ever enters the
 * server-rendered HTML of this page.
 */

export const dynamic = "force-dynamic";

const uuidPattern = /^[0-9a-f]{8}-[0-9a-f]{4}-[1-5][0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$/iu;

export default async function PresentationDisplayPage({
  params,
}: {
  readonly params: Promise<{ readonly sessionId: string }>;
}) {
  const { sessionId } = await params;
  if (!uuidPattern.test(sessionId)) {
    notFound();
  }
  return (
    <main aria-label="Patient presentation display">
      <PresentationDisplayScreen sessionId={sessionId} />
    </main>
  );
}
