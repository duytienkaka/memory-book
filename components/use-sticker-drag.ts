import { useRef, useState, type PointerEvent } from "react";
import { isStickerCorner, type StickerCorner } from "../lib/model";

type Drag = { index: number; pointerId: number; startX: number; startY: number; moved: boolean };

export function useStickerDrag(onDrop: (index: number, corner: StickerCorner) => void, scrollPage = false) {
  const [ghost, setGhost] = useState<{ index: number; x: number; y: number; corner?: StickerCorner }>();
  const active = useRef<Drag | null>(null);
  const skipClick = useRef(false);
  const surface = useRef<HTMLElement>(null);

  function start(event: PointerEvent<HTMLButtonElement>, index: number) {
    if (!event.isPrimary || event.button !== 0) return;
    active.current = { index, pointerId: event.pointerId, startX: event.clientX, startY: event.clientY, moved: false };
    skipClick.current = false;
    event.currentTarget.setPointerCapture(event.pointerId);
  }

  function cornerAt(x: number, y: number) {
    const target = document.elementFromPoint(x, y)?.closest<HTMLElement>("[data-corner]");
    const corner = target?.dataset.corner;
    return target && surface.current?.contains(target) && isStickerCorner(corner) ? corner : undefined;
  }

  function move(event: PointerEvent<HTMLButtonElement>) {
    const drag = active.current;
    if (!drag || drag.pointerId !== event.pointerId) return;
    if (Math.hypot(event.clientX - drag.startX, event.clientY - drag.startY) >= 7) drag.moved = true;
    if (!drag.moved) return;
    if (scrollPage) {
      if (event.clientY < 90) window.scrollBy({ top: -18, behavior: "instant" });
      if (event.clientY > window.innerHeight - 55) window.scrollBy({ top: 18, behavior: "instant" });
    }
    setGhost({ index: drag.index, x: event.clientX, y: event.clientY, corner: cornerAt(event.clientX, event.clientY) });
  }

  function end(event: PointerEvent<HTMLButtonElement>, cancelled = false) {
    const drag = active.current;
    if (!drag || drag.pointerId !== event.pointerId) return;
    active.current = null;
    setGhost(undefined);
    if (!drag.moved || cancelled) return;
    skipClick.current = true;
    const corner = cornerAt(event.clientX, event.clientY);
    if (corner) onDrop(drag.index, corner);
  }

  function events(index: number, onSelect: () => void) {
    return {
      onPointerDown: (event: PointerEvent<HTMLButtonElement>) => start(event, index),
      onPointerMove: move,
      onPointerUp: (event: PointerEvent<HTMLButtonElement>) => end(event),
      onPointerCancel: (event: PointerEvent<HTMLButtonElement>) => end(event, true),
      onLostPointerCapture: (event: PointerEvent<HTMLButtonElement>) => end(event, true),
      onClick: () => {
        if (skipClick.current) { skipClick.current = false; return; }
        onSelect();
      },
    };
  }

  return { ghost, events, surface };
}

export type StickerDrag = ReturnType<typeof useStickerDrag>;
