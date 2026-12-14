import AsyncStorage from "@react-native-async-storage/async-storage";

const queueKey = "sokyniem.capture-queue.v1";

export type QueuedPhoto = {
  id: string;
  uri: string;
  bookId: string;
  capturedAt: string;
  status: "waiting" | "uploading" | "failed";
};

export async function readCaptureQueue(): Promise<QueuedPhoto[]> {
  const saved = await AsyncStorage.getItem(queueKey);
  if (!saved) return [];
  try {
    const parsed: unknown = JSON.parse(saved);
    return Array.isArray(parsed) ? parsed as QueuedPhoto[] : [];
  } catch {
    return [];
  }
}

export async function addQueuedPhoto(photo: QueuedPhoto) {
  const current = await readCaptureQueue();
  const next = [...current, photo];
  await AsyncStorage.setItem(queueKey, JSON.stringify(next));
  return next;
}

export async function removeQueuedPhoto(id: string) {
  const next = (await readCaptureQueue()).filter((photo) => photo.id !== id);
  await AsyncStorage.setItem(queueKey, JSON.stringify(next));
  return next;
}
