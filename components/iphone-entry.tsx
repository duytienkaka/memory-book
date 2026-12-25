"use client";

import { useEffect, useState } from "react";
import { IphoneJournal } from "./iphone-journal";
import { StartupSplash } from "./startup-splash";

export function IphoneEntry() {
  const [fallback, setFallback] = useState(false);

  useEffect(() => {
    const controller = new AbortController();
    const check = setTimeout(() => controller.abort(), 2500);
    let current = true;
    void fetch("/iphone-app/version.json", { cache: "no-store", signal: controller.signal })
      .then(async response => {
        if (!response.ok) throw new Error("Flutter web bundle is unavailable.");
        const version = await response.json();
        if (typeof version.version !== "string") throw new Error("Invalid web bundle metadata.");
        if (current) location.replace("/iphone-app/");
      })
      .catch(() => { if (current) setFallback(true); })
      .finally(() => clearTimeout(check));
    return () => {
      current = false;
      clearTimeout(check);
      controller.abort();
    };
  }, []);

  return fallback ? <><IphoneJournal /><StartupSplash /></> :
    <main aria-busy="true" style={{ minHeight: "100dvh", background: "#f5edf8" }} />;
}
