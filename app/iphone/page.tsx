import type { Viewport } from "next";
import { IphoneJournal } from "../../components/iphone-journal";

export const viewport: Viewport = { viewportFit: "cover", themeColor: "#f5edf8" };

export default function IphonePage() {
  return <IphoneJournal />;
}
