import type { Metadata, Viewport } from "next";
import type { ReactNode } from "react";

import "./globals.css";

export const metadata: Metadata = {
  description: "Development application shell",
  title: "GraftVision Web",
};

// ACCESSIBILITY-002: responsive viewport without disabling pinch zoom, so
// 200% zoom reflow stays usable on mobile devices.
export const viewport: Viewport = {
  initialScale: 1,
  width: "device-width",
};

export default function RootLayout({ children }: Readonly<{ children: ReactNode }>) {
  return (
    <html lang="en">
      <body>{children}</body>
    </html>
  );
}
