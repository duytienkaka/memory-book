import { useState } from "react";
import { Image as ImageIcon } from "lucide-react";
import { defaultStickers, entryBackgrounds, entryDecoration, entryThemes, isEntryBackground, isEntryTheme, isStickerCorner, stickerCorners,
  stickerNames, type EntryDecoration as Decoration, type StickerCorner } from "../lib/model";
import { Sticker } from "./theme-stamps";
import { useStickerDrag } from "./use-sticker-drag";

const corners = Object.keys(stickerCorners).filter(isStickerCorner);
const paperColors = ["paper", "rose", "mint", "lilac"] as const;
const illustratedBackgrounds = ["clouds", "hills", "stars"] as const;

export function EntryDecoration({ value, onChange, disabled }: {
  value: Decoration;
  onChange: (value: Decoration) => void;
  disabled: boolean;
}) {
  const [selected, setSelected] = useState<number | null>(null);
  const [announcement, setAnnouncement] = useState("");
  const { theme, stickers, background } = value;

  function place(index: number, corner: StickerCorner | null) {
    onChange({ ...value, stickers: stickers.map((current, i) => i === index ? corner : current) });
    setSelected(null);
    if (theme) setAnnouncement(stickerNames[theme][index] + (corner ? " · " + stickerCorners[corner] : " đã gỡ"));
  }

  const { ghost, events, surface } = useStickerDrag(place);

  return <div className="entry-theme">
    <div className="decoration-selects">
      <label><span>Chủ đề <small>(tùy chọn)</small></span>
        <select value={theme ?? ""} disabled={disabled} onChange={(event) => {
          const next = isEntryTheme(event.target.value) ? event.target.value : null;
          setSelected(null);
          setAnnouncement("");
          onChange(entryDecoration(next, { background }));
        }}>
          <option value="">Không có chủ đề</option>
          {Object.entries(entryThemes).map(([id, label]) => <option key={id} value={id}>{label}</option>)}
        </select>
      </label>
      <label>Nền trang<select value={background} disabled={disabled} onChange={(event) => {
        if (isEntryBackground(event.target.value)) onChange({ ...value, background: event.target.value });
      }}>
        <optgroup label="Màu giấy">{paperColors.map((id) => <option key={id} value={id}>{entryBackgrounds[id]}</option>)}</optgroup>
        <optgroup label="Hình nền hoạt hình">{illustratedBackgrounds.map((id) => <option key={id} value={id}>{entryBackgrounds[id]}</option>)}</optgroup>
      </select></label>
    </div>
    {(theme || background !== "paper") && <div className="decoration-editor">
      {theme && <div className="sticker-palette" data-theme={theme} aria-label="Chọn sticker">
        {stickerNames[theme].map((name, index) => <button key={name} type="button" disabled={disabled}
          aria-label={name} aria-pressed={stickers[index] !== null}
          onClick={() => place(index, stickers[index] ? null : defaultStickers(theme)[index])}>
          <Sticker theme={theme} index={index} /><span>{name}</span>
        </button>)}
      </div>}
      {theme && <p className="form-hint">Bật hoặc tắt sticker ở trên. Kéo sticker sang góc khác, hoặc chạm sticker rồi chạm tên góc.</p>}
      <div ref={(element) => { surface.current = element; }} className="decoration-board" data-background={background} aria-label="Xem trước trang trí">
        {theme && corners.map((corner) => <div className="decoration-corner" data-corner={corner} data-theme={theme}
          data-drag-over={ghost?.corner === corner || undefined} key={corner}>
          <button className="corner-target" type="button" disabled={disabled || selected === null}
            onClick={() => { if (selected !== null) place(selected, corner); }}>{stickerCorners[corner]}</button>
          <div className="corner-stickers">
            {stickers.map((current, index) => current === corner && <button key={index} type="button" className="positioned-sticker"
              disabled={disabled} aria-label={"Di chuyển " + stickerNames[theme][index]} aria-pressed={selected === index}
              {...events(index, () => setSelected((current) => current === index ? null : index))}>
              <Sticker theme={theme} index={index} transform={value.transforms[index]} />
            </button>)}
          </div>
        </div>)}
        <div className="decoration-board-content" aria-hidden="true"><span /><ImageIcon size={22} /></div>
      </div>
      {theme && ghost && <div className="sticker-ghost" data-theme={theme}
        style={{ left: ghost.x, top: ghost.y }} aria-hidden="true"><Sticker theme={theme} index={ghost.index} transform={value.transforms[ghost.index]} /></div>}
      <span className="sr-only" role="status">{announcement}</span>
    </div>}
  </div>;
}
