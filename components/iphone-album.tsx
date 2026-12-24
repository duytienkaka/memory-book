"use client";

import { BookOpen, ChevronDown, ChevronLeft, ChevronRight, ImageOff, X } from "lucide-react";
import { useEffect, useRef, useState } from "react";
import { cloudPhotoDays, signedPhoto } from "../lib/cloud";
import { driveImage } from "../lib/drive";
import { dateLabel, type Book, type Photo } from "../lib/model";

type PhotoDay = Awaited<ReturnType<typeof cloudPhotoDays>>[number];
type Frame = { photo: Photo; day: string };
const pageSize = 30;
const dayLabel = (day: string) => dateLabel(day, { weekday: "short", day: "numeric", month: "numeric", year: "numeric" });

export function IphoneBookPicker({ label, books, selected, onSelect, disabled }: {
  label: string; books: Book[]; selected: string; onSelect: (id: string) => void; disabled?: boolean;
}) {
  return <label className="iphone-book-select">
    <BookOpen size={18} aria-hidden="true" />
    <select aria-label={label} value={selected} onChange={event => onSelect(event.target.value)} disabled={disabled}>
      {books.map(book => <option key={book.id} value={book.id}>{book.title}{book.role === "owner" ? "" : " · Sổ tham gia"}</option>)}
    </select>
    <ChevronDown size={17} aria-hidden="true" />
  </label>;
}

export function IphoneAlbum({ books, book, selectBook }: {
  books?: Book[]; book?: Book; selectBook: (id: string) => void;
}) {
  return <section className="iphone-album">
    <h2>Album</h2>
    {book && books && <IphoneBookPicker label="Sổ để xem album" books={books} selected={book.id} onSelect={selectBook} />}
    {book ? <AlbumDays key={book.id} bookId={book.id} />
      : <div className="iphone-empty" role="status">{books ? "Bạn chưa có sổ nào." : "Đang tải sổ…"}</div>}
  </section>;
}

function AlbumDays({ bookId }: { bookId: string }) {
  const [days, setDays] = useState<PhotoDay[]>([]);
  const [page, setPage] = useState(0);
  const [attempt, setAttempt] = useState(0);
  const [busy, setBusy] = useState(true);
  const [failed, setFailed] = useState(false);
  const [more, setMore] = useState(false);
  const [current, setCurrent] = useState<number>();
  const frames = days.flatMap(day => day.photos.map(photo => ({ photo, day: day.day })));

  useEffect(() => {
    const controller = new AbortController();
    void cloudPhotoDays(bookId, page * pageSize, pageSize, controller.signal).then(items => {
      if (controller.signal.aborted) return;
      setDays(previous => previous.concat(items.filter(item => !previous.some(day => day.id === item.id))));
      setMore(items.length === pageSize);
      setBusy(false);
    }, () => {
      if (!controller.signal.aborted) {
        setFailed(true);
        setBusy(false);
      }
    });
    return () => controller.abort();
  }, [bookId, page, attempt]);

  return <>
    {days.map(day => <section key={day.id} className="iphone-day">
      <header><h3>{dayLabel(day.day)}</h3><span>{day.photos.length} ảnh</span></header>
      <div className="iphone-grid">
        {day.photos.map((photo, index) => <button key={photo.id} type="button"
          aria-label={`Mở ảnh ${index + 1} ngày ${dayLabel(day.day)}`}
          onClick={() => setCurrent(frames.findIndex(frame => frame.photo.id === photo.id))}>
          <AlbumImage photo={photo} thumbnail />
        </button>)}
      </div>
    </section>)}
    {busy && <div className="iphone-empty" role="status">Đang tải album…</div>}
    {failed && <div className="iphone-empty" role="alert">
      Chưa tải được album.
      <button className="iphone-secondary" type="button" onClick={() => {
        setFailed(false); setBusy(true); setAttempt(value => value + 1);
      }}>Thử lại</button>
    </div>}
    {!busy && !failed && !days.length && <div className="iphone-empty">Sổ này chưa có ảnh.</div>}
    {!busy && !failed && more && <button className="iphone-secondary iphone-more" type="button" onClick={() => {
      setBusy(true); setPage(value => value + 1);
    }}>Xem thêm ngày</button>}
    {current !== undefined && frames[current] && <IphonePhotoViewer
      frames={frames} position={current} move={setCurrent} close={() => setCurrent(undefined)} />}
  </>;
}

function AlbumImage({ photo, thumbnail = false }: { photo: Photo; thumbnail?: boolean }) {
  const target = useRef<HTMLSpanElement>(null);
  const [visible, setVisible] = useState(!thumbnail);
  const [result, setResult] = useState<{ src?: string; failed?: boolean }>();
  const [attempt, setAttempt] = useState(0);

  useEffect(() => {
    if (visible || !target.current) return;
    const observer = new IntersectionObserver(entries => {
      if (entries.some(entry => entry.isIntersecting)) setVisible(true);
    }, { rootMargin: "120px" });
    observer.observe(target.current);
    return () => observer.disconnect();
  }, [visible]);

  useEffect(() => {
    if (!visible) return;
    const controller = new AbortController();
    const isDrive = photo.url.startsWith("drive:");
    let objectUrl: string | undefined;
    const load = isDrive ? driveImage(photo.id, photo.url, thumbnail, controller.signal) : signedPhoto(photo.url);
    void load.then(src => {
      if (isDrive) objectUrl = src;
      if (controller.signal.aborted) {
        if (isDrive) URL.revokeObjectURL(src);
        return;
      }
      setResult({ src });
    }, () => {
      if (!controller.signal.aborted) setResult({ failed: true });
    });
    return () => {
      controller.abort();
      if (objectUrl) URL.revokeObjectURL(objectUrl);
    };
  }, [attempt, photo.id, photo.url, thumbnail, visible]);

  return <span ref={target} className="iphone-album-image">
    {result?.src && <img alt={thumbnail ? "" : "Ảnh kỷ niệm"} src={result.src} onError={() => setResult({ failed: true })} />}
    {result?.failed && (thumbnail ? <ImageOff size={20} aria-hidden="true" />
      : <button className="iphone-secondary" type="button" onClick={() => { setResult(undefined); setAttempt(value => value + 1); }}>Thử tải lại ảnh</button>)}
    {!thumbnail && !result && <span className="iphone-spinner" role="status" aria-label="Đang tải ảnh" />}
  </span>;
}

function IphonePhotoViewer({ frames, position, move, close }: {
  frames: Frame[]; position: number; move: (index: number) => void; close: () => void;
}) {
  const dialog = useRef<HTMLDialogElement>(null);
  const swipe = useRef<{ x: number; y: number } | null>(null);
  const current = frames[position];
  useEffect(() => {
    const element = dialog.current;
    element?.showModal();
    const oldOverflow = document.body.style.overflow;
    document.body.style.overflow = "hidden";
    return () => {
      element?.close();
      document.body.style.overflow = oldOverflow;
    };
  }, []);

  function step(delta: number) {
    const next = position + delta;
    if (next >= 0 && next < frames.length) move(next);
  }

  return <dialog ref={dialog} className="iphone-viewer" aria-label="Xem ảnh toàn màn hình"
    onCancel={event => { event.preventDefault(); close(); }}
    onKeyDown={event => {
      if (event.key === "ArrowLeft") step(-1);
      if (event.key === "ArrowRight") step(1);
    }}>
    <header><button type="button" onClick={close} aria-label="Đóng ảnh"><X size={25} /></button></header>
    <div className="iphone-viewer-photo"
      onTouchStart={event => {
        const touch = event.touches[0];
        swipe.current = { x: touch.clientX, y: touch.clientY };
      }}
      onTouchEnd={event => {
        const start = swipe.current;
        swipe.current = null;
        if (!start) return;
        const touch = event.changedTouches[0];
        const x = touch.clientX - start.x;
        if (Math.abs(x) > 48 && Math.abs(x) > Math.abs(touch.clientY - start.y)) step(x < 0 ? 1 : -1);
      }}>
      <AlbumImage key={current.photo.id} photo={current.photo} />
    </div>
    <footer>
      <button type="button" aria-label="Ảnh trước" disabled={!position} onClick={() => step(-1)}><ChevronLeft /></button>
      <span aria-live="polite">{dayLabel(current.day)} · {position + 1}/{frames.length}</span>
      <button type="button" aria-label="Ảnh tiếp theo" disabled={position + 1 === frames.length} onClick={() => step(1)}><ChevronRight /></button>
    </footer>
  </dialog>;
}
