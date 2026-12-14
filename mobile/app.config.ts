import type { ExpoConfig } from "expo/config";

const config: ExpoConfig = {
  name: "Sổ Kỷ Niệm",
  slug: "so-ky-niem",
  scheme: "sokyniem",
  version: "0.1.0",
  orientation: "portrait",
  userInterfaceStyle: "light",
  plugins: [
    ["expo-camera", { cameraPermission: "Cho phép Sổ Kỷ Niệm chụp khoảnh khắc để lưu vào sổ.", recordAudioAndroid: false }],
    "expo-router",
    "expo-secure-store",
    "expo-updates",
  ],
  updates: process.env.EXPO_PUBLIC_EAS_PROJECT_ID
    ? { url: `https://u.expo.dev/${process.env.EXPO_PUBLIC_EAS_PROJECT_ID}`, checkAutomatically: "ON_LOAD", fallbackToCacheTimeout: 0 }
    : undefined,
  extra: {
    supabaseUrl: process.env.EXPO_PUBLIC_SUPABASE_URL,
    supabaseKey: process.env.EXPO_PUBLIC_SUPABASE_PUBLISHABLE_KEY,
    eas: { projectId: process.env.EXPO_PUBLIC_EAS_PROJECT_ID },
  },
  experiments: { typedRoutes: true },
  runtimeVersion: { policy: "appVersion" },
  android: { package: "vn.sokyniem.app" },
  ios: { bundleIdentifier: "vn.sokyniem.app", supportsTablet: false },
};

export default config;
