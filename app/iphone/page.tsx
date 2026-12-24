import type { Viewport } from "next";
import { IphoneJournal } from "../../components/iphone-journal";
import { StartupSplash } from "../../components/startup-splash";

export const viewport: Viewport = { viewportFit: "cover", themeColor: "#f5edf8" };

export default function IphonePage() {
  return <><IphoneJournal /><StartupSplash /></>;
}
