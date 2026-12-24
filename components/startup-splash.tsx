import { Camera } from "lucide-react";
import "./startup-splash.css";

export function StartupSplash() {
  return <div className="skn-startup" aria-hidden="true">
    <span className="skn-startup-camera"><Camera size={64} strokeWidth={1.7} /></span>
    <span className="skn-startup-flash" />
  </div>;
}
