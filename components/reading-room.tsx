import { useCallback, useEffect, useRef, useState, type CSSProperties, type MouseEvent } from "react";
import { createPortal } from "react-dom";
import { BookHeart, MailOpen, Plus, Leaf } from "lucide-react";
import type { Book } from "../lib/model";
import { BookCover } from "./book-cover";

type Flight = { book: Book; image?: string; style: CSSProperties };

function coverFor(book: Book) {
  const firstPhoto = book.entries[0]?.photos[0]?.url;
  return {
    color: book.coverColor ?? (book.role === "owner" ? "fern" : "peach"),
    path: book.coverPath ?? (!book.coverColor && firstPhoto?.startsWith("/") ? firstPhoto : null),
  } as const;
}

export function ReadingRoom({ own, shared, loading, onCreate, onRead }: {
  own: Book[];
  shared: Book[];
  loading: boolean;
  onCreate: () => void;
  onRead: (id: string) => void;
}) {
  const [flight, setFlight] = useState<Flight>();
  const finished = useRef(false);

  const finishOpening = useCallback(() => {
    if (!flight || finished.current) return;
    finished.current = true;
    onRead(flight.book.id);
  }, [flight, onRead]);
  useEffect(() => {
    if (!flight) return;
    const complete = window.setTimeout(finishOpening, 1450);
    return () => window.clearTimeout(complete);
  }, [flight, finishOpening]);

  function pull(book: Book, event: MouseEvent<HTMLButtonElement>) {
    if (flight) return;
    const spine = event.currentTarget;
    if (window.matchMedia("(prefers-reduced-motion: reduce)").matches) {
      onRead(book.id);
      return;
    }
    const bounds = spine.getBoundingClientRect();
    const closedWidth = bounds.height * .75;
    const width = Math.min((window.innerWidth - 28) * .5, window.innerHeight * .47, 249);
    const height = width / .75;
    const centerX = window.innerWidth / 2 - bounds.left - closedWidth / 2;
    setFlight({
      book,
      image: spine.querySelector("img")?.currentSrc,
      style: {
        left: bounds.left, top: bounds.top, width: closedWidth, height: bounds.height,
        "--flight-spine": `${bounds.width}px`,
        "--flight-x": `${centerX}px`,
        "--flight-open-x": `${centerX + width / 2}px`,
        "--flight-y": `${(window.innerHeight - height) * .46 + height / 2 - bounds.top - bounds.height / 2}px`,
        "--flight-scale": width / closedWidth,
      } as CSSProperties,
    });
  }

  function shelf(items: Book[], sharedShelf = false) {
    const label = sharedShelf ? "Sổ được mời" : "Sổ của tôi";
    return <section className="room-shelf" aria-label={label}>
      <h2>{sharedShelf ? <MailOpen size={16} /> : <BookHeart size={16} />}{label}</h2>
      <div className="room-book-row" data-shared={sharedShelf || undefined}>
        {loading ? <div className="room-loading" role="status" aria-label="Đang tải tủ sách">
          <span className="skeleton" /><span className="skeleton" /><span className="skeleton" />
        </div> : items.length === 0 ? <p className="room-shelf-empty">
          {sharedShelf ? "Chưa có sổ được mời." : "Tạo cuốn sổ đầu tiên của bạn."}
        </p> : items.map((book) => {
          const cover = coverFor(book);
          const access = sharedShelf ? `${book.owner} · ${book.role === "viewer" ? "Chỉ xem" : "Có thể chỉnh sửa"}` : undefined;
          return <button key={book.id} className="room-book room-spine" type="button"
            data-cover-color={cover.color} disabled={Boolean(flight)} data-pulling={flight?.book.id === book.id || undefined}
            onClick={(event) => pull(book, event)} title={access ? `${book.title} · ${access}` : book.title}
            aria-label={book.title} aria-description={access}>
            <strong>{book.title}</strong>
            <BookCover {...cover} />
          </button>;
        })}
      </div>
    </section>;
  }

  return <section className="reading-room" aria-labelledby="room-title">
    <div className="room-layout">
      <div className="room-intro">
        <h1 id="room-title">Phòng đọc</h1>
        <p>Chọn một cuốn sổ trên kệ để mở.</p>
        <button className="button primary" type="button" disabled={Boolean(flight)} onClick={onCreate}><Plus size={17} /> Tạo sổ</button>
        <div className="room-furniture" aria-hidden="true">
          <div className="room-window"><span /></div>
          <div className="room-table">
            <div className="room-lamp"><span className="room-lamp-shade" /><span className="room-lamp-base" /></div>
            <div className="room-table-surface" />
            <div className="room-table-drawer" />
          </div>
        </div>
      </div>
      <div className="room-cabinet" aria-label="Tủ sách">
        {shelf(own)}
        <div className="room-display room-display-split" aria-hidden="true">
          <div><span className="shelf-cat"><i /></span></div>
          <div><span className="room-display-plant"><Leaf size={31} /><Leaf size={23} /><Leaf size={27} /></span></div>
        </div>
        {shelf(shared, true)}
        <div className="room-display room-display-split" aria-hidden="true">
          <div />
          <div><span className="room-display-stack" /></div>
        </div>
        <div className="room-display room-display-wide" aria-hidden="true"><div /></div>
        <div className="room-display room-display-split" aria-hidden="true">
          <div><span className="room-display-box" /></div>
          <div />
        </div>
      </div>
    </div>
    {flight && createPortal(<div className="room-opening" onAnimationEnd={(event) => {
      if (event.target === event.currentTarget && event.animationName === "room-opening-veil") finishOpening();
    }}>
      <span className="sr-only" role="status">Đang mở {flight.book.title}</span>
      <div className="room-opening-book" style={flight.style} aria-hidden="true">
        <div className="room-opening-volume">
          <div className="room-opening-spine room-spine" data-cover-color={coverFor(flight.book).color}>
            <strong>{flight.book.title}</strong>
            <BookCover {...coverFor(flight.book)} path={flight.image || coverFor(flight.book).path} />
          </div>
          <div className="room-opening-paper"><BookHeart size={19} /></div>
          <div className="room-opening-front">
            <div className="room-opening-face"><BookCover {...coverFor(flight.book)} path={flight.image || coverFor(flight.book).path} /></div>
            <div className="room-opening-lining" />
          </div>
        </div>
      </div>
    </div>, document.body)}
  </section>;
}
