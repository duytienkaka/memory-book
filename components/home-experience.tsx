"use client";

import { useSyncExternalStore } from "react";
import { IphoneJournal } from "./iphone-journal";
import { Journal } from "./journal";
import { iphoneLoginReturn } from "../lib/auth-navigation";

const listen = () => () => {};

function useIphoneHome() {
  return useSyncExternalStore(listen, () => {
    if (new URLSearchParams(location.search).has("desktop")) return false;
    return matchMedia("(display-mode: standalone)").matches ||
      Boolean((navigator as Navigator & { standalone?: boolean }).standalone) ||
      sessionStorage.getItem(iphoneLoginReturn) === "1";
  }, () => false);
}

export function HomeExperience() {
  return useIphoneHome() ? <IphoneJournal /> : <Journal />;
}
