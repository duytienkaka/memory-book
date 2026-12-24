import type { Metadata } from "next";
import "./styles.css";
import "./desk.css";
import "./themes.css";
import "./decoration.css";
import "./book-covers.css";
import "./reading-room.css";
import "./landscape.css";
import "./storybook-room.css";
import "./archive.css";

export const metadata: Metadata = {
  title: "Sổ Kỷ Niệm",
  verification: { google: "6gXQWA7qufVtVWr76Xm-GuNkWM_2BGsqiNO-ixTq_PU" },
  description: "Lưu ảnh và ghi chú theo ngày trong cuốn sổ của bạn.",
  manifest: "/manifest.webmanifest",
  icons: { apple: [{ url: "/iphone/icon-180.png", sizes: "180x180" }] },
  appleWebApp: { capable: true, title: "Sổ Kỷ Niệm", statusBarStyle: "black-translucent" },
  other: { "page-type": "software", "site-kind": "software" },
};

export default function RootLayout({ children }: Readonly<{ children: React.ReactNode }>) {
  return <html lang="vi" data-type="software"><body>{children}</body></html>;
}
