export type Role = "owner" | "viewer" | "editor";
export type BookMember = { id: string; name: string; role: Exclude<Role, "owner"> };
export type Photo = { id: string; url: string; kind?: "full" | "preview" };
export const entryThemes = {
  birthday: "Sinh nhật",
  travel: "Du lịch",
  movie: "Xem phim",
  cafe: "Hẹn cà phê",
  outdoors: "Ngoài trời",
  milestone: "Cột mốc",
};
export type EntryTheme = keyof typeof entryThemes;
export function isEntryTheme(value: unknown): value is EntryTheme {
  return typeof value === "string" && Object.hasOwn(entryThemes, value);
}
export const stickerCorners = {
  "top-left": "Trên trái",
  "top-right": "Trên phải",
  "bottom-left": "Dưới trái",
  "bottom-right": "Dưới phải",
};
export type StickerCorner = keyof typeof stickerCorners;
export const entryBackgrounds = {
  paper: "Giấy kem",
  rose: "Hồng phấn",
  mint: "Xanh bạc hà",
  lilac: "Tím nhạt",
  clouds: "Mây bồng bềnh",
  hills: "Đồi truyện tranh",
  stars: "Bầu trời sao",
};
export type EntryBackground = keyof typeof entryBackgrounds;
export const stickerNames = {
  birthday: ["Bánh sinh nhật", "Nến", "Bóng bay", "Hoa", "Quà"],
  travel: ["Máy bay", "Tháp Eiffel", "Công trình cổ"],
  movie: ["Cuộn phim", "Máy quay", "Ghế", "Bảng clapper"],
  cafe: ["Cà phê", "Bánh quy", "Hoa"],
  outdoors: ["Ngọn núi", "Rừng cây", "Lều"],
  milestone: ["Mũ tốt nghiệp", "Cờ", "Hoa"],
};
export type StickerTransform = [size: number, rotation: number];
export type EntryDecoration = {
  background: EntryBackground;
  stickers: (StickerCorner | null)[];
  transforms: StickerTransform[];
  theme: EntryTheme | null;
};
export type Entry = { id: string; day: string; note: string; photos: Photo[]; theme?: EntryTheme | null; decoration?: EntryDecoration };

export function isStickerCorner(value: unknown): value is StickerCorner {
  return typeof value === "string" && Object.hasOwn(stickerCorners, value);
}

export function isEntryBackground(value: unknown): value is EntryBackground {
  return typeof value === "string" && Object.hasOwn(entryBackgrounds, value);
}

export function defaultStickers(theme: EntryTheme | null): EntryDecoration["stickers"] {
  return theme ? stickerNames[theme].map((_, index) => index < 2 ? "top-right" : "bottom-left") : [];
}

export function stickerTransform(value: unknown): StickerTransform {
  const [size, rotation] = Array.isArray(value) ? value : [];
  return [
    Number.isInteger(size) ? Math.min(135, Math.max(65, size)) : 100,
    Number.isInteger(rotation) ? Math.min(180, Math.max(-180, rotation)) : 0,
  ];
}

export function entryDecoration(theme: EntryTheme | null, saved: unknown): EntryDecoration {
  const value = saved && typeof saved === "object" ? saved as Partial<EntryDecoration> : {};
  const savedStickers = value.stickers;
  const stickers = theme && value.theme === theme && Array.isArray(savedStickers) ?
    stickerNames[theme].map((_, index) => isStickerCorner(savedStickers[index]) ? savedStickers[index] : null) : defaultStickers(theme);
  const transforms = stickers.map((_, index) => stickerTransform(value.theme === theme ? value.transforms?.[index] : null));
  return { background: isEntryBackground(value.background) ? value.background : "paper", stickers, transforms, theme };
}
export const bookCoverColors = {
  fern: "Xanh dương xỉ",
  peach: "Đào trầm",
  lake: "Xanh hồ",
  lilac: "Tím hoa cà",
  ochre: "Vàng mật ong",
  cocoa: "Nâu ca cao",
};
export type BookCoverColor = keyof typeof bookCoverColors;
export type Book = {
  id: string; title: string; description: string; owner: string; role: Role; entries: Entry[];
  coverColor?: BookCoverColor | null; coverPath?: string | null;
};

export function isBookCoverColor(value: unknown): value is BookCoverColor {
  return typeof value === "string" && Object.hasOwn(bookCoverColors, value);
}
export type Invitation = { bookId: string; title: string; owner: string; role: Exclude<Role, "owner"> };
export type Demo = { books: Book[]; codes: Record<string, Invitation>; declined: string[] };

const photo = (name: string): Photo => ({ id: name, url: "/demo/" + name + ".jpg" });
const shared: Book = {
  id: "shared",
  title: "Một ngày bên biển",
  description: "Cuốn sổ của Minh An",
  owner: "Minh An",
  role: "viewer",
  entries: [{ id: "beach", day: "2026-07-11", note: "Cả nhóm đứng lại bên biển đến lúc trời tắt nắng.", photos: [photo("sea")], theme: "outdoors" }],
};

export const initialDemo: Demo = {
  books: [{
    id: "first", title: "Những ngày ở Đà Lạt", description: "Một chuyến đi tháng mười", owner: "Bạn", role: "owner",
    entries: [
      { id: "first-day", day: "2026-10-17", note: "Dậy thật sớm để đón sương. Cả nhóm dừng xe giữa rừng thông, chỉ để đứng yên và nghe gió một lúc.", photos: ["forest", "lake", "hills", "morning", "road"].map(photo), theme: "travel" },
      { id: "second-day", day: "2026-10-18", note: "Đi men theo bờ hồ. Sáng nay, mọi thứ có vẻ chậm hơn một chút.", photos: [photo("lake"), photo("road")] },
      { id: "third-day", day: "2026-10-19", note: "Chúng mình ghé qua con đường này lần cuối trước khi về.", photos: [photo("hills")] },
    ],
  }],
  codes: {},
  declined: [],
};

export function demoInvitation(state: Demo, code: string): Invitation | undefined {
  if (state.declined.includes(code)) return undefined;
  if (code === "MINHAN26") return { bookId: shared.id, title: shared.title, owner: shared.owner, role: "viewer" };
  return state.codes[code];
}

export function joinDemo(state: Demo, code: string, accept: boolean): Demo {
  const invite = demoInvitation(state, code);
  if (!invite) throw new Error("Mã mời không còn hiệu lực.");
  if (state.books.some((book) => book.id === invite.bookId && book.role === "owner")) {
    throw new Error("Bạn đang là chủ của cuốn sổ này.");
  }
  if (!accept) return { ...state, declined: [...state.declined, code] };
  if (state.books.some((book) => book.id === invite.bookId)) return state;
  return { ...state, books: [...state.books, shared] };
}

export function localDay() {
  const now = new Date();
  return [now.getFullYear(), now.getMonth() + 1, now.getDate()].map((n) => String(n).padStart(2, "0")).join("-");
}

export function dateLabel(day: string, options: Intl.DateTimeFormatOptions) {
  return new Intl.DateTimeFormat("vi-VN", { ...options, timeZone: "UTC" }).format(new Date(day + "T12:00:00Z"));
}
