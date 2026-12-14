import { initialDemo, type Demo } from "./model";

function openStore(): Promise<IDBDatabase> {
  return new Promise((resolve, reject) => {
    const request = indexedDB.open("so-ky-niem", 1);
    request.onupgradeneeded = () => request.result.createObjectStore("state");
    request.onsuccess = () => resolve(request.result);
    request.onerror = () => reject(request.error);
  });
}

export async function readDemo(): Promise<Demo> {
  const db = await openStore();
  try {
    return await new Promise((resolve, reject) => {
      const request = db.transaction("state").objectStore("state").get("journal");
      request.onsuccess = () => resolve(request.result ?? initialDemo);
      request.onerror = () => reject(request.error);
    });
  } finally {
    db.close();
  }
}

export async function changeDemo(change: (current: Demo) => Demo): Promise<Demo> {
  const db = await openStore();
  try {
    return await new Promise((resolve, reject) => {
      const transaction = db.transaction("state", "readwrite");
      const store = transaction.objectStore("state");
      const request = store.get("journal");
      let next: Demo;
      request.onsuccess = () => {
        try {
          next = change(request.result ?? initialDemo);
          store.put(next, "journal");
        } catch (error) {
          reject(error);
          transaction.abort();
        }
      };
      transaction.oncomplete = () => resolve(next);
      transaction.onabort = () => reject(transaction.error ?? new Error("Không thể lưu cuốn sổ."));
    });
  } finally {
    db.close();
  }
}
