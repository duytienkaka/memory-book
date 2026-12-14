import { createClient } from "@supabase/supabase-js";
import * as SecureStore from "expo-secure-store";

const url = process.env.EXPO_PUBLIC_SUPABASE_URL;
const key = process.env.EXPO_PUBLIC_SUPABASE_PUBLISHABLE_KEY;

// iOS Keychain entries are limited in size on some devices. Keep the whole
// auth session encrypted at rest while splitting larger Supabase sessions.
const storage = {
  async getItem(itemKey: string) {
    const first = await SecureStore.getItemAsync(itemKey);
    if (!first) return null;
    try {
      const marker = JSON.parse(first) as { __secureChunks?: number };
      if (marker.__secureChunks) {
        const parts = await Promise.all(Array.from({ length: marker.__secureChunks }, (_, index) =>
          SecureStore.getItemAsync(`${itemKey}.${index}`)));
        return parts.every((part): part is string => part !== null) ? parts.join("") : null;
      }
    } catch { /* regular session string */ }
    return first;
  },
  async setItem(itemKey: string, value: string) {
    await storage.removeItem(itemKey);
    const chunkSize = 1800;
    if (value.length <= chunkSize) return SecureStore.setItemAsync(itemKey, value);
    const chunks = Array.from({ length: Math.ceil(value.length / chunkSize) }, (_, index) =>
      value.slice(index * chunkSize, (index + 1) * chunkSize));
    await Promise.all(chunks.map((part, index) => SecureStore.setItemAsync(`${itemKey}.${index}`, part)));
    await SecureStore.setItemAsync(itemKey, JSON.stringify({ __secureChunks: chunks.length }));
  },
  async removeItem(itemKey: string) {
    const first = await SecureStore.getItemAsync(itemKey);
    try {
      const marker = first ? JSON.parse(first) as { __secureChunks?: number } : {};
      if (marker.__secureChunks) await Promise.all(Array.from({ length: marker.__secureChunks }, (_, index) =>
        SecureStore.deleteItemAsync(`${itemKey}.${index}`)));
    } catch { /* no chunks to remove */ }
    await SecureStore.deleteItemAsync(itemKey);
  },
};

export const backend = url && key
  ? createClient(url, key, {
      auth: {
        storage,
        autoRefreshToken: true,
        persistSession: true,
        detectSessionInUrl: false,
      },
    })
  : null;
