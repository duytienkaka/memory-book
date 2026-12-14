import { useEffect, useState } from "react";
import { BookHeart } from "lucide-react";
import { loadCoverThumb } from "../lib/cloud";
import type { BookCoverColor } from "../lib/model";

export async function coverThumbnail(file: Blob) {
  if (!file.type.startsWith("image/") || file.size === 0 || file.size > 25 * 1024 * 1024) {
    throw new Error("Hãy chọn ảnh bìa tối đa 25 MB.");
  }
  const url = URL.createObjectURL(file);
  try {
    const image = new Image();
    image.src = url;
    await image.decode();
    const canvas = document.createElement("canvas");
    canvas.width = 360;
    canvas.height = 480;
    const context = canvas.getContext("2d");
    if (!context) throw new Error("Không tạo được ảnh bìa trên trình duyệt này.");
    const scale = Math.max(canvas.width / image.naturalWidth, canvas.height / image.naturalHeight);
    const width = image.naturalWidth * scale;
    const height = image.naturalHeight * scale;
    context.fillStyle = "#fff8ec";
    context.fillRect(0, 0, canvas.width, canvas.height);
    context.drawImage(image, (canvas.width - width) / 2, (canvas.height - height) / 2, width, height);
    return canvas.toDataURL("image/jpeg", .78);
  } finally {
    URL.revokeObjectURL(url);
  }
}

function CoverPhoto({ path }: { path: string }) {
  const [source, setSource] = useState("");
  const [failed, setFailed] = useState(false);
  const direct = path.startsWith("data:") || path.startsWith("/") || path.startsWith("blob:");
  useEffect(() => {
    if (direct) return;
    let current = true;
    let url: string | undefined;
    void loadCoverThumb(path).then((image) => {
      if (!current) return;
      url = URL.createObjectURL(image);
      setSource(url);
    }, () => { if (current) setFailed(true); });
    return () => {
      current = false;
      if (url) URL.revokeObjectURL(url);
    };
  }, [direct, path]);
  const image = direct ? path : source;
  return image && !failed ? <img src={image} alt="" onError={() => setFailed(true)} /> : <BookHeart size={19} />;
}

export function BookCover({ color, path, preview = false }: {
  color?: BookCoverColor | null;
  path?: string | null;
  preview?: boolean;
}) {
  return <span className={preview ? "mini-cover book-cover-preview" : "mini-cover"} data-cover-color={color ?? undefined}
    data-custom-cover={Boolean(path || color) || undefined} aria-hidden="true">
    {path ? <CoverPhoto key={path} path={path} /> : <BookHeart size={preview ? 29 : 19} />}
  </span>;
}
