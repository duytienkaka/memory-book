(() => {
  let database;
  const types = {
    ".jpg": "image/jpeg", ".jpeg": "image/jpeg", ".png": "image/png",
    ".webp": "image/webp", ".gif": "image/gif", ".avif": "image/avif",
  };

  function open() {
    if (database) return database;
    database = new Promise((resolve, reject) => {
      const request = indexedDB.open("sokyniem.queued-photos", 1);
      request.onupgradeneeded = () => request.result.createObjectStore("photos");
      request.onsuccess = () => resolve(request.result);
      request.onerror = () => reject(request.error);
      request.onblocked = () => reject(new Error("Hãy đóng thẻ Sổ Kỷ Niệm khác rồi thử lại."));
    }).catch(error => {
      database = undefined;
      throw error;
    });
    return database;
  }

  async function store(mode, action) {
    const db = await open();
    return new Promise((resolve, reject) => {
      const transaction = db.transaction("photos", mode);
      const request = action(transaction.objectStore("photos"));
      transaction.oncomplete = () => resolve(request.result);
      transaction.onabort = () => reject(transaction.error || new Error("Không lưu được ảnh."));
      transaction.onerror = () => reject(transaction.error || request.error);
    });
  }

  async function toJpeg(bytes, type, cropToFrame) {
    const image = new Image();
    const url = URL.createObjectURL(new Blob([bytes], { type }));
    try {
      image.src = url;
      await image.decode();
      const side = Math.min(image.naturalWidth, image.naturalHeight);
      const width = cropToFrame ? side : image.naturalWidth;
      const height = cropToFrame ? side : image.naturalHeight;
      const scale = Math.min(1, 1600 / Math.max(width, height));
      const canvas = document.createElement("canvas");
      canvas.width = Math.max(1, Math.round(width * scale));
      canvas.height = Math.max(1, Math.round(height * scale));
      canvas.getContext("2d").drawImage(
        image, Math.floor((image.naturalWidth - width) / 2), Math.floor((image.naturalHeight - height) / 2),
        width, height, 0, 0, canvas.width, canvas.height,
      );
      return await new Promise((resolve, reject) => {
        canvas.toBlob(blob => blob ? resolve(blob) : reject(new Error("Không đọc được ảnh.")), "image/jpeg", cropToFrame ? .94 : .9);
      });
    } finally {
      URL.revokeObjectURL(url);
    }
  }

  globalThis.sknPhotoStore = {
    async put(key, bytes, cropToFrame) {
      const extension = key.slice(key.lastIndexOf("."));
      const type = types[extension];
      let photo = new Blob([bytes], { type });
      if (cropToFrame || !type || photo.size > 25 * 1024 * 1024) {
        photo = await toJpeg(bytes, type || ([".heic", ".heif"].includes(extension) ? "image/" + extension.slice(1) : ""), cropToFrame);
        key = key.slice(0, key.lastIndexOf(".")) + ".jpg";
      }
      await store("readwrite", photos => photos.put(photo, key));
      return key;
    },
    async read(key) {
      const photo = await store("readonly", photos => photos.get(key));
      if (!photo) throw new Error("Ảnh không còn trên thiết bị.");
      return new Uint8Array(await photo.arrayBuffer());
    },
    remove(key) {
      return store("readwrite", photos => photos.delete(key));
    },
  };
})();
