import type { Viewport } from "next";
import { IphoneEntry } from "../../components/iphone-entry";

export const viewport: Viewport = { viewportFit: "cover", themeColor: "#f5edf8" };

export default function IphonePage() {
  return <IphoneEntry />;
}
