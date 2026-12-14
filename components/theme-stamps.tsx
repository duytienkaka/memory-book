import { Armchair, Cake, Clapperboard, Coffee, Cookie, Film, Flag, Flower2, Gift, GraduationCap, Landmark, Mountain, Plane, Tent, Trees, Video } from "lucide-react";
import type { CSSProperties } from "react";
import { entryThemes, stickerCorners, stickerNames, type EntryDecoration, type EntryTheme, type StickerCorner, type StickerTransform } from "../lib/model";
import type { StickerDrag } from "./use-sticker-drag";

function Candle() {
  return <svg viewBox="0 0 24 24" fill="none" stroke="currentColor" strokeWidth="1.6" strokeLinecap="round" strokeLinejoin="round">
    <path d="M12 2c4 4 4 7 0 7s-4-3 0-7ZM12 9v2m-3 9v-8h6v8m-8 1h10" />
  </svg>;
}

function Balloons() {
  return <svg viewBox="0 0 24 24" fill="none" stroke="currentColor" strokeWidth="1.6" strokeLinecap="round" strokeLinejoin="round">
    <ellipse cx="7" cy="8" rx="4" ry="5" /><ellipse cx="17" cy="7" rx="4" ry="5" />
    <path d="M7 13c0 4 4 4 4 8m6-9c0 5-3 5-3 9" />
  </svg>;
}

function EiffelTower() {
  return <svg viewBox="0 0 24 24" fill="none" stroke="currentColor" strokeWidth="1.6" strokeLinecap="round" strokeLinejoin="round">
    <path d="M12 2v3m-1 0h2c.5 7 3 12 7 16h-5c-1-4-5-4-6 0H4c4-4 6.5-9 7-16ZM7.5 16h9M9.5 11h5" />
  </svg>;
}

const stamps = {
  birthday: [Cake, Candle, Balloons, Flower2, Gift],
  travel: [Plane, EiffelTower, Landmark],
  movie: [Film, Video, Armchair, Clapperboard],
  cafe: [Coffee, Cookie, Flower2],
  outdoors: [Mountain, Trees, Tent],
  milestone: [GraduationCap, Flag, Flower2],
};

export function Sticker({ theme, index, transform }: { theme: EntryTheme; index: number; transform?: StickerTransform }) {
  const Icon = stamps[theme][index];
  const style = transform ? { "--sticker-scale": transform[0] / 100, "--sticker-angle": transform[1] + "deg" } as CSSProperties : undefined;
  return <span className="sticker" style={style} aria-hidden="true"><Icon /></span>;
}

type Editing = {
  selected: number | null;
  select: (index: number) => void;
  move: (index: number, corner: StickerCorner) => void;
  drag: StickerDrag;
  busy: boolean;
};

export function ThemeStamps({ theme, placement, decoration, editing, onEdit }: {
  theme: EntryTheme;
  placement: "upper" | "lower";
  decoration: EntryDecoration;
  editing?: Editing;
  onEdit?: () => void;
}) {
  const prefix = placement === "upper" ? "top" : "bottom";
  const showStickers = decoration.stickers.some((corner) => corner?.startsWith(prefix));
  if (placement === "lower" && !showStickers && !editing) return null;
  return <div className={"theme-stamps theme-stamps-" + placement} data-theme={theme}>
    {placement === "upper" && <div className="theme-labels">
      <span className="theme-stamps-name">{entryThemes[theme]}</span>
      {onEdit && <button className="sticker-edit-trigger" type="button" onClick={onEdit}>Sửa sticker</button>}
    </div>}
    {(showStickers || editing) && <div className="theme-corner-pair">
      {(["left", "right"] as const).map((side) => {
        const corner = `${prefix}-${side}` as StickerCorner;
        return <div key={corner} className="theme-stamps-art" data-corner={corner}
          data-drag-over={editing?.drag.ghost?.corner === corner || undefined}>
          {editing && <button type="button" className="corner-target" disabled={editing.selected === null || editing.busy}
            onClick={() => { if (editing.selected !== null) editing.move(editing.selected, corner); }}>{stickerCorners[corner]}</button>}
          {decoration.stickers.map((assigned, index) => assigned === corner && (editing ?
            <button key={index} type="button" className="sticker-slot positioned-sticker" disabled={editing.busy}
              aria-label={"Di chuyển " + stickerNames[theme][index]} aria-pressed={editing.selected === index}
              {...editing.drag.events(index, () => editing.select(index))}>
              <Sticker theme={theme} index={index} transform={decoration.transforms[index]} />
            </button> :
            <span className="sticker-slot" key={index}><Sticker theme={theme} index={index} transform={decoration.transforms[index]} /></span>))}
        </div>;
      })}
    </div>}
  </div>;
}
