"use client";

import { useCallback, useEffect, useRef, useState, type FormEvent, type TouchEvent } from "react";
import { createPortal } from "react-dom";
import { ArrowDown, ArrowLeft, ArrowRight, ArrowUp, BookHeart, BookOpen, CircleAlert, Clock3, CalendarDays, Check, ChevronDown, ChevronLeft, ChevronRight, Copy, FolderOpen, FolderPlus, Image as ImageIcon, ImagePlus, LibraryBig, LoaderCircle, LockKeyhole, LogOut, MailOpen, NotebookTabs, Pencil, Plus, Trash2, Upload, UserRound, UserRoundPlus, UsersRound, X, RotateCw } from "lucide-react";
import type { User } from "@supabase/supabase-js";
import { answerCloudInvite, cloud, hasCloud, cloudBookMembers, cloudBooks, cloudEntries, createCloudBook, deleteCloudBook, deleteCloudEntry, leaveCloudBook, makeCloudInvite, manageCloudBookMember, peekCloudInvite, saveCloudBookDriveEntry, saveCloudEntry, saveCloudStickers, signInWithGoogle, signedPhoto, updateCloudBook, updateCloudBookCover } from "../lib/cloud";
import { bindBookDriveFolder, bookDriveFolder, chooseFolder, chooseImages, connect, connected, createFolder, disconnect, downloadDriveImage, driveConfigured, driveImage, ensureBookDriveFolder, imageTypes, prepareGoogle, registerGoogleDrive, upload, uploadBookPhoto, type DriveItem, type Folder } from "../lib/drive";
import { changeDemo, readDemo } from "../lib/local";
import { bookCoverColors, dateLabel, demoInvitation, entryDecoration, initialDemo, isBookCoverColor, isEntryTheme, joinDemo, localDay, stickerNames, stickerTransform, type Book, type BookCoverColor, type BookMember, type Entry, type EntryDecoration as Decoration, type Invitation, type Photo, type StickerCorner } from "../lib/model";
import { Sticker, ThemeStamps } from "./theme-stamps";
import { EntryDecoration } from "./entry-decoration";
import { useStickerDrag } from "./use-sticker-drag";
import { BookCover, coverThumbnail } from "./book-cover";
import { ReadingRoom } from "./reading-room";

type Panel = "new" | "editBook" | "cover" | "edit" | "entry" | "invite" | "join" | "album" | "account" | "deleteBook" | "deleteEntry" | "members" | "leaveBook" | "bookDrive";
const panelIcons = { new: BookHeart, editBook: Pencil, cover: BookHeart, edit: Pencil, entry: Pencil, invite: MailOpen, join: MailOpen, album: ImageIcon, account: UserRound, deleteBook: Trash2, deleteEntry: Trash2, members: UsersRound, leaveBook: LogOut, bookDrive: FolderOpen };
type Turn = { from: number; direction: "forward" | "backward" };
type UploadRow = { key: string; file: File } & (
  { status: "waiting" | "uploading" } | { status: "uploaded"; id: string } | { status: "failed"; message: string }
);
type DraftPhoto =
  | { key: string; kind: "existing"; photo: Photo }
  | { key: string; kind: "drive"; item: DriveItem }
  | { key: string; kind: "file"; row: UploadRow };
type Notice = { text: string; tone: "success" | "error" | "info" };

function ReaderSkeleton({ label }: { label: string }) {
  return <div className="reader-skeleton" role="status">
    <span className="sr-only">{label}</span>
    <div className="skeleton sk-title" aria-hidden="true" />
    <div className="notebook" aria-hidden="true">
      <div className="binding">
        <div className="paper paper-left"><div className="skeleton sk-date" /><div className="skeleton sk-line" /><div className="skeleton sk-photo" /></div>
        <div className="paper paper-right"><div className="skeleton sk-date" /><div className="skeleton sk-photo" /></div>
      </div>
    </div>
  </div>;
}

const roles = { owner: "Chủ sổ", viewer: "Chỉ xem", editor: "Có thể chỉnh sửa" };
const shortMonth = (day: string) => "Tháng " + Number(day.slice(5, 7));
const errorText = (error: unknown) => typeof error === "object" && error && "message" in error ? String(error.message) : "Có lỗi xảy ra. Vui lòng thử lại.";

function Picture({ photo, alt }: { photo: Photo; alt: string }) {
  const isLocal = photo.url.startsWith("/") || photo.url.startsWith("data:");
  const [result, setResult] = useState<{ path: string; url: string }>();
  useEffect(() => {
    if (isLocal) return;
    let current = true;
    let objectUrl: string | undefined;
    const load = photo.url.startsWith("drive:") ? driveImage(photo.id, photo.url) : signedPhoto(photo.url);
    load.then(
      (url) => {
        if (url.startsWith("blob:")) objectUrl = url;
        if (current) setResult({ path: photo.url, url });
        else if (objectUrl) URL.revokeObjectURL(objectUrl);
      },
      () => { if (current) setResult({ path: photo.url, url: "" }); },
    );
    return () => {
      current = false;
      if (objectUrl) URL.revokeObjectURL(objectUrl);
    };
  }, [isLocal, photo.url, photo.id]);
  const source = isLocal ? photo.url : result?.path === photo.url ? result.url : undefined;
  return source ? <img src={source} alt={alt} /> :
    source === "" ? <span className="photo-placeholder" aria-label={alt}><ImageIcon size={22} />Không tải được ảnh</span> :
      <span className="photo-placeholder skeleton" role="status"><span className="sr-only">Đang tải ảnh</span></span>;
}

function FilePrint({ file }: { file: File }) {
  const [preview, setPreview] = useState("");
  const [failed, setFailed] = useState(false);
  useEffect(() => {
    const url = URL.createObjectURL(file);
    setPreview(url);
    return () => URL.revokeObjectURL(url);
  }, [file]);
  return <span className="attachment-icon" aria-hidden="true">
    {preview && !failed ? <img src={preview} alt="" onError={() => setFailed(true)} /> : <ImageIcon size={22} />}
  </span>;
}

export function Journal() {
  const [mounted, setMounted] = useState(false);
  const [demo, setDemo] = useState(initialDemo);
  const [user, setUser] = useState<User | null>(null);
  const [booksLoading, setBooksLoading] = useState(Boolean(cloud));
  const [remoteBooks, setRemoteBooks] = useState<Book[]>([]);
  const [remoteEntries, setRemoteEntries] = useState<{ bookId: string; entries: Entry[] }>();
  const [active, setActive] = useState("");
  const [pageIndex, setPageIndex] = useState(0);
  const [turn, setTurn] = useState<Turn | null>(null);
  const [revision, setRevision] = useState(0);
  const [panel, setPanel] = useState<Panel | null>(null);
  const [bookDrive, setBookDrive] = useState<{ id: string; name: string | null }>();
  const [coverMode, setCoverMode] = useState<"color" | "image">("color");
  const [coverColor, setCoverColor] = useState<BookCoverColor>("fern");
  const [coverImage, setCoverImage] = useState<{ thumbnail: string; name: string; file?: File }>();
  const [members, setMembers] = useState<BookMember[] | null>(null);
  const [removingMember, setRemovingMember] = useState<BookMember>();
  const [code, setCode] = useState("");
  const [invitation, setInvitation] = useState<Invitation>();
  const [issued, setIssued] = useState("");
  const [albumIndex, setAlbumIndex] = useState(0);
  const [entryDay, setEntryDay] = useState("");
  const [decoration, setDecoration] = useState(() => entryDecoration(null, null));
  const [stickerDraft, setStickerDraft] = useState<{ pageId: string; decoration: Decoration }>();
  const [selectedSticker, setSelectedSticker] = useState<number | null>(null);
  const stickerDrag = useStickerDrag(moveSticker, true);
  const stickerTools = useRef<HTMLDivElement>(null);
  const [removed, setRemoved] = useState<string[]>([]);
  const [picked, setPicked] = useState<DriveItem[]>([]);
  const [folderDraft, setFolderDraft] = useState<string | null>(null);
  const [folder, setFolder] = useState<Folder>();
  const [driveSession, setDriveSession] = useState(0);
  const [entryFiles, setEntryFiles] = useState<UploadRow[]>([]);
  const [photoOrder, setPhotoOrder] = useState<string[]>([]);
  const [dropActive, setDropActive] = useState(false);
  const [transfer, setTransfer] = useState<"upload" | "save" | null>(null);
  const [busy, setBusy] = useState(false);
  const [signingIn, setSigningIn] = useState(false);
  const [ready, setReady] = useState(false);
  const [problem, setProblem] = useState("");
  const [notice, setNotice] = useState<Notice | null>(null);
  const notify = (text: string, tone: Notice["tone"] = "success") => setNotice({ text, tone });
  const dialog = useRef<HTMLDialogElement>(null);
  const attachments = useRef<HTMLElement>(null);
  const timeline = useRef<HTMLOListElement>(null);
  const opener = useRef<HTMLElement | null>(null);
  const driveRegistration = useRef<{ userId: string; token: string; done: Promise<void> } | null>(null);
  const mainContent = useRef<HTMLElement>(null);
  const [showBookInfo, setShowBookInfo] = useState(false);
  const bookMenu = useRef<HTMLDetailsElement>(null);
  const bookMenuTrigger = useRef<HTMLElement>(null);
  const swipe = useRef<{ x: number; y: number } | null>(null);
  const books = cloud ? remoteBooks : demo.books;
  const book = books.find((item) => item.id === active);
  const entries = cloud ? remoteEntries?.bookId === active ? remoteEntries.entries : [] : book?.entries ?? [];
  const index = Math.min(pageIndex, Math.max(0, entries.length - 1));
  const entry = entries[index];
  useEffect(() => {
    const list = timeline.current;
    const current = list?.querySelector('[aria-current="date"]');
    if (!list || !current) return;
    const visible = list.getBoundingClientRect();
    const target = current.getBoundingClientRect();
    const left = target.left < visible.left ? target.left - visible.left : Math.max(0, target.right - visible.right);
    const top = target.top < visible.top ? target.top - visible.top : Math.max(0, target.bottom - visible.bottom);
    if (left || top) list.scrollBy({ left, top, behavior: "instant" });
  }, [entry?.id]);
  const editingStickers = Boolean(entry && stickerDraft?.pageId === entry.id);
  const folderKey = "drive-folder:" + (user?.id ?? "local") + ":" + active;
  const linked = connected() && folder;
  const storageFolder = bookDrive?.id === active ? bookDrive?.name : undefined;
  const maySetUpDrive = book?.role === "owner" || book?.role === "editor";
  useEffect(() => {
    if (!cloud || !user || !active) return;
    let current = true;
    bookDriveFolder(active).then(async name => {
      if (name || !maySetUpDrive || !current) return name;
      const registration = driveRegistration.current;
      if (registration?.userId === user.id) await registration.done;
      return current ? ensureBookDriveFolder(active) : null;
    }).then(
      name => { if (current) setBookDrive({ id: active, name }); },
      () => { if (current) setBookDrive({ id: active, name: null }); },
    );
    return () => { current = false; };
  }, [active, user, maySetUpDrive]);
  const total = entryFiles.length + picked.length;
  const failed = entryFiles.filter((row) => row.status === "failed").length;
  const uploaded = entryFiles.filter((row) => row.status === "uploaded").length;
  const previousPhotos = entries.find((item) => item.day === entryDay)?.photos ?? [];
  const draftPhotos = new Map<string, DraftPhoto>();
  for (const photo of previousPhotos) {
    if (!removed.includes(photo.id)) draftPhotos.set(photo.id, { key: photo.id, kind: "existing", photo });
  }
  for (const item of picked) {
    const key = "drive:" + item.id;
    draftPhotos.set(key, { key, kind: "drive", item });
  }
  for (const row of entryFiles) draftPhotos.set(row.key, { key: row.key, kind: "file", row });
  const orderedPhotos = [...new Set([...photoOrder, ...draftPhotos.keys()])]
    .flatMap(key => draftPhotos.get(key) ?? []);
  useEffect(() => {
    if (transfer === "upload") attachments.current?.querySelector("h3")?.scrollIntoView({ block: "nearest" });
    if (!transfer && failed) attachments.current?.querySelector(".attachment-failed")?.scrollIntoView({ block: "nearest" });
  }, [transfer, failed]);
  useEffect(() => {
    setMounted(true);
    if (driveConfigured) void prepareGoogle().catch(() => {});
  }, []);
  useEffect(() => {
    function dismissOutside(event: PointerEvent) {
      const menu = bookMenu.current;
      if (menu?.open && event.target instanceof Node && !menu.contains(event.target)) menu.open = false;
    }
    function dismissOnEscape(event: KeyboardEvent) {
      const menu = bookMenu.current;
      if (event.key !== "Escape" || !menu?.open) return;
      menu.open = false;
      bookMenuTrigger.current?.focus();
    }
    document.addEventListener("pointerdown", dismissOutside);
    document.addEventListener("keydown", dismissOnEscape);
    return () => {
      document.removeEventListener("pointerdown", dismissOutside);
      document.removeEventListener("keydown", dismissOnEscape);
    };
  }, []);
  useEffect(() => {
    const saved = localStorage.getItem(folderKey);
    setFolder(saved ? JSON.parse(saved) : undefined);
  }, [folderKey]);
  const owned = book?.role === "owner";
  const editable = owned || book?.role === "editor";
  const albumPhoto = entry?.photos[albumIndex];
  const loadingPages = Boolean(cloud && book && remoteEntries?.bookId !== active);

  useEffect(() => {
    if (!cloud) {
      let current = true;
      readDemo().then(
        (state) => { if (current) { setDemo(state); setReady(true); } },
        (error) => { if (current) notify(errorText(error), "error"); },
      );
      return () => { current = false; };
    }
    const { data } = cloud.auth.onAuthStateChange((event, session) => {
      setUser(session?.user ?? null);
      const token = session?.provider_refresh_token;
      if (session && token && driveRegistration.current?.token !== token) {
        // Use the supplied session directly. Calling getSession inside this callback can block.
        const done = registerGoogleDrive(session).catch(() => {
          if (driveRegistration.current?.token === token) {
            setNotice({ text: "Bạn đã đăng nhập. Có thể cấp lại quyền Drive trong Tài khoản nếu cần lưu ảnh.", tone: "info" });
          }
        });
        driveRegistration.current = { userId: session.user.id, token, done };
      }
      if (event === "SIGNED_IN" && session) setPanel((current) => current === "account" ? null : current);
      setReady(true);
      if (!session) setBooksLoading(false);
      if (event === "SIGNED_OUT") {
        driveRegistration.current = null;
        disconnect();
        setPanel(null);
        setRemoteBooks([]);
        setRemoteEntries(undefined);
        setActive("");
      }
    });
    return () => data.subscription.unsubscribe();
  }, []);

  const refresh = useCallback(async (account: User) => {
    const list = await cloudBooks(account);
    setRemoteBooks(list);
    setBooksLoading(false);
    setActive((current) => list.some((item) => item.id === current) ? current : "");
  }, []);

  useEffect(() => {
    if (user) void refresh(user).catch((error) => {
      setBooksLoading(false);
      notify(errorText(error), "error");
    });
  }, [user, refresh]);

  useEffect(() => {
    if (!cloud || !user || !active) return;
    let current = true;
    cloudEntries(active).then(
      (items) => { if (current) setRemoteEntries({ bookId: active, entries: items }); },
      (error) => { if (current) { setRemoteEntries({ bookId: active, entries: [] }); notify(errorText(error), "error"); } },
    );
    return () => { current = false; };
  }, [active, user, revision]);

  useEffect(() => {
    if (panel && !dialog.current?.open) dialog.current?.showModal();
    if (!panel && dialog.current?.open) dialog.current.close();
  }, [panel]);

  useEffect(() => {
    if (!notice || notice.tone === "error") return;
    const timer = window.setTimeout(() => setNotice(null), 5500);
    return () => window.clearTimeout(timer);
  }, [notice]);

  const flip = useCallback((step: number) => {
    const next = index + step;
    if (editingStickers || !step || next < 0 || next >= entries.length) return;
    setTurn(window.matchMedia("(prefers-reduced-motion: reduce)").matches
      ? null
      : { from: index, direction: step > 0 ? "forward" : "backward" });
    setPageIndex(next);
  }, [editingStickers, index, entries.length]);

  useEffect(() => {
    if (editingStickers) stickerTools.current?.scrollIntoView({ block: "start" });
  }, [editingStickers]);

  useEffect(() => {
    function onKey(event: KeyboardEvent) {
      if (event.altKey || event.ctrlKey || event.metaKey || event.defaultPrevented) return;
      const step = event.key === "ArrowLeft" ? -1 : event.key === "ArrowRight" ? 1 : 0;
      if (!step || (event.target instanceof HTMLElement && event.target.closest("input, textarea, select"))) return;
      if (panel === "album") setAlbumIndex((i) => Math.max(0, Math.min((entry?.photos.length ?? 1) - 1, i + step)));
      else if (!panel && book) flip(step);
    }
    window.addEventListener("keydown", onKey);
    return () => window.removeEventListener("keydown", onKey);
  }, [book, entry, flip, panel]);

  function finishSwipe(event: TouchEvent, step: (value: number) => void) {
    const start = swipe.current;
    swipe.current = null;
    const end = event.changedTouches[0];
    if (!start || !end) return;
    const dx = end.clientX - start.x;
    if (Math.abs(dx) > 60 && Math.abs(dx) > Math.abs(end.clientY - start.y) * 1.5) step(dx < 0 ? 1 : -1);
  }

  const choose = useCallback((id: string) => {
    setStickerDraft(undefined);
    setTurn(null);
    setActive(id);
    setPageIndex(0);
    window.scrollTo({ top: 0, behavior: "instant" });
    requestAnimationFrame(() => mainContent.current?.focus({ preventScroll: true }));
  }, []);

  function startStickerEdit(page: Entry) {
    const draft = entryDecoration(page.theme ?? null, page.decoration);
    setSelectedSticker(null);
    setProblem("");
    setDropActive(false);
    setNotice(null);
    setStickerDraft({ pageId: page.id, decoration: draft });
  }

  function moveSticker(index: number, corner: StickerCorner) {
    if (!stickerDraft || busy) return;
    const stickers = stickerDraft.decoration.stickers.map((current, i) => i === index ? corner : current);
    setStickerDraft({ ...stickerDraft, decoration: { ...stickerDraft.decoration, stickers } });
    setSelectedSticker(index);
  }

  function adjustSticker(setting: 0 | 1, value: number) {
    if (!stickerDraft || selectedSticker === null || busy) return;
    const transforms = stickerDraft.decoration.transforms.map((current, index) => {
      if (index !== selectedSticker) return current;
      return stickerTransform(setting === 0 ? [value, current[1]] : [current[0], value]);
    });
    setStickerDraft({ ...stickerDraft, decoration: { ...stickerDraft.decoration, transforms } });
  }

  async function saveStickers() {
    if (!book || !entry || !stickerDraft || !editingStickers || !editable || busy) return;
    const next = stickerDraft.decoration;
    await act(async () => {
      if (cloud && user) {
        await saveCloudStickers(book.id, entry.id, next);
        setRemoteEntries((current) => current?.bookId === book.id ? {
          bookId: book.id, entries: current.entries.map((page) => page.id === entry.id ? { ...page, decoration: next } : page),
        } : current);
        setRevision((current) => current + 1);
      } else {
        setDemo(await changeDemo((current) => ({
          ...current, books: current.books.map((item) => item.id !== book.id ? item : {
            ...item, entries: item.entries.map((page) => page.id !== entry.id || page.theme !== next.theme ? page : {
              ...page, decoration: { ...next, background: entryDecoration(page.theme ?? null, page.decoration).background },
            }),
          }),
        })));
      }
      setStickerDraft(undefined);
      notify("Đã lưu sticker.");
    });
  }

  function open(next: Panel, trigger: HTMLElement | null = document.activeElement as HTMLElement | null) {
    setTurn(null);
    if (bookMenu.current) bookMenu.current.open = false;
    opener.current = trigger;
    setProblem("");
    setDropActive(false);
    setNotice(null);
    setCode("");
    setInvitation(undefined);
    setIssued("");
    selectEntryDay(next === "edit" ? entry.day : localDay());
    setFolderDraft(null);
    setRemoved([]);
    setPicked([]);
    setEntryFiles([]);
    if (next === "cover" && book) {
      setCoverMode(book.coverPath ? "image" : "color");
      setCoverColor(book.coverColor ?? "fern");
      setCoverImage(undefined);
    }
    setRemovingMember(undefined);
    if (next === "members") {
      setMembers(null);
      void loadMembers();
    }
    setPanel(next);
  }

  function selectEntryDay(day: string) {
    setEntryDay(day);
    setPhotoOrder([]);
    setRemoved([]);
    const page = entries.find((item) => item.day === day);
    setDecoration(entryDecoration(page?.theme ?? null, page?.decoration));
  }

  function close() {
    if (busy) return;
    setPanel(null);
  }

  async function act(operation: () => Promise<void>) {
    setBusy(true);
    setNotice(null);
    setProblem("");
    try { await operation(); }
    catch (error) { setProblem(errorText(error)); }
    finally { setBusy(false); }
  }

  async function saveBook(event: FormEvent<HTMLFormElement>) {
    event.preventDefault();
    const data = new FormData(event.currentTarget);
    const title = String(data.get("title")).trim();
    const description = String(data.get("description")).trim();
    await act(async () => {
      if (!title) throw new Error("Hãy nhập tên cuốn sổ.");
      if (panel === "editBook") {
        if (!book || !owned) throw new Error("Chỉ chủ sổ mới có thể sửa thông tin.");
        if (cloud) {
          const updated = await updateCloudBook(book.id, title, description);
          setRemoteBooks((current) => current.map((item) => item.id === book.id ? { ...item, ...updated } : item));
        } else {
          setDemo(await changeDemo((current) => {
            if (!current.books.some((item) => item.id === book.id && item.role === "owner")) {
              throw new Error("Cuốn sổ không còn tồn tại hoặc bạn không có quyền sửa.");
            }
            return {
              ...current,
              books: current.books.map((item) => item.id === book.id ? { ...item, title, description } : item),
              codes: Object.fromEntries(Object.entries(current.codes).map(([code, invite]) =>
                [code, invite.bookId === book.id ? { ...invite, title } : invite])),
            };
          }));
        }
        notify("Đã lưu thông tin sổ.");
      } else if (cloud && user) {
        const bookId = await createCloudBook(title, description);
        const registration = driveRegistration.current;
        if (registration?.userId === user.id) await registration.done;
        const readyFolder = await ensureBookDriveFolder(bookId).catch(() => null);
        await refresh(user);
        if (readyFolder) notify("Đã tạo sổ và thư mục Google Drive.");
        else notify("Đã tạo sổ. Mở Tài khoản để cấp quyền Drive nếu thư mục chưa được tạo.", "info");
      } else {
        const item: Book = { id: crypto.randomUUID(), title, description, owner: "Bạn", role: "owner", entries: [] };
        setDemo(await changeDemo((state) => ({ ...state, books: [...state.books, item] })));
        notify("Đã đặt sổ mới lên kệ.");
      }
      setPanel(null);
    });
  }

  async function saveCover(event: FormEvent<HTMLFormElement>) {
    event.preventDefault();
    if (!book || !owned || busy || (coverMode === "image" && !coverImage && !book.coverPath)) return;
    await act(async () => {
      const useImage = coverMode === "image";
      if (useImage && coverImage?.file) {
        if (!linked) throw new Error("Hãy kết nối lại Drive để tải ảnh bìa.");
        await upload(coverImage.file, linked);
      }
      if (cloud) {
        const updated = await updateCloudBookCover(book, coverColor, useImage, coverImage?.thumbnail);
        setRemoteBooks((current) => current.map((item) => item.id === book.id ? { ...item, ...updated } : item));
      } else {
        setDemo(await changeDemo((current) => ({
          ...current, books: current.books.map((item) => item.id === book.id && item.role === "owner" ? {
            ...item, coverColor, coverPath: useImage ? coverImage?.thumbnail ?? item.coverPath : null,
          } : item),
        })));
      }
      setPanel(null);
      notify("Đã lưu bìa sổ.");
    });
  }

  async function loadMembers() {
    if (!book || !owned || !cloud) return;
    await act(async () => setMembers(await cloudBookMembers(book.id)));
  }

  async function changeMember(member: BookMember, role: BookMember["role"] | null) {
    if (!book || !owned || !cloud || busy) return;
    await act(async () => {
      await manageCloudBookMember(book.id, member.id, role);
      setMembers((current) => current?.flatMap((item) =>
        item.id !== member.id ? [item] : role ? [{ ...item, role }] : []) ?? null);
      setRemovingMember(undefined);
      notify(role ? "Đã cập nhật quyền của thành viên." : "Đã gỡ thành viên khỏi sổ.");
    });
  }

  async function removeSelection() {
    if (!book || busy) return;
    if (panel === "deleteEntry" && entry && owned) {
      await act(async () => {
        if (cloud) {
          await deleteCloudEntry(book.id, entry.id);
          setRemoteEntries((current) => current?.bookId === book.id ?
            { bookId: book.id, entries: current.entries.filter((page) => page.id !== entry.id) } : current);
          setRevision((value) => value + 1);
        } else {
          setDemo(await changeDemo((current) => ({
            ...current,
            books: current.books.map((item) => item.id === book.id && item.role === "owner" ?
              { ...item, entries: item.entries.filter((page) => page.id !== entry.id) } : item),
          })));
        }
        setPageIndex(index);
        setPanel(null);
        notify("Đã xóa ngày kỷ niệm.");
      });
    } else if ((panel === "deleteBook" && owned) || (panel === "leaveBook" && !owned)) {
      const leaving = panel === "leaveBook";
      await act(async () => {
        if (cloud) {
          if (leaving) await leaveCloudBook(book.id);
          else await deleteCloudBook(book.id);
          setRemoteBooks((current) => current.filter((item) => item.id !== book.id));
          setRemoteEntries(undefined);
        } else {
          const state = await changeDemo((current) => ({
            ...current,
            books: current.books.filter((item) => item.id !== book.id || (leaving ? item.role === "owner" : item.role !== "owner")),
            codes: leaving ? current.codes : Object.fromEntries(Object.entries(current.codes).filter(([, invite]) => invite.bookId !== book.id)),
          }));
          setDemo(state);
        }
        choose("");
        setPanel(null);
        notify(leaving ? "Đã rời khỏi sổ." : "Đã xóa cuốn sổ.");
      });
    }
  }

  async function linkDrive() {
    const account = await connect();
    if (folder && folder.account !== account) {
      if (total) {
        disconnect();
        throw new Error("Hãy kết nối lại đúng tài khoản Drive để giữ các ảnh đã chọn.");
      }
      setFolder(undefined);
    }
    setDriveSession((value) => value + 1);
  }

  async function selectFolder() {
    const next = await chooseFolder(dialog.current!);
    if (next) await applyFolder(next);
  }

  async function applyFolder(next: Folder) {
    if (panel === "bookDrive" && book) {
      const name = await bindBookDriveFolder(book.id, next);
      setBookDrive({ id: book.id, name });
      notify("Đã cập nhật thư mục lưu ảnh của sổ.");
    }
    useDriveFolder(next);
  }

  function useDriveFolder(next: Folder) {
    setFolderDraft(null);
    localStorage.setItem(folderKey, JSON.stringify(next));
    setFolder(next);
    setPicked([]);
    setEntryFiles([]);
  }

  async function createDriveFolder() {
    if (!folderDraft?.trim()) return;
    await act(async () => {
      await applyFolder(await createFolder(folderDraft));
      notify("Đã tạo và liên kết thư mục Drive.");
    });
  }

  function driveFolderFields(locked = false) {
    return <>
      {!driveConfigured ? <details className="drive-setup">
        <summary>Thiết lập Google Drive để thêm ảnh</summary>
        <p>Chủ website cần bật Drive API và Google Picker API trong <a href="https://console.cloud.google.com/" target="_blank" rel="noreferrer">Google Cloud</a>, rồi cấu hình Client ID và khóa Picker theo README.</p>
      </details> : !connected() ? <div className="drive-connect">
        <FolderOpen size={22} aria-hidden="true" />
        <div><strong>Google Drive</strong><small>Chọn ảnh có sẵn hoặc tải ảnh lên Drive của bạn.</small></div>
        <button className="button outline" type="button" onClick={() => void act(linkDrive)}>Kết nối Google Drive</button>
      </div> : <>
        {panel !== "bookDrive" && folder && <div className="drive-current"><FolderOpen size={18} /><div><small>Thư mục lưu ảnh</small><strong>{folder.name}</strong></div></div>}
        {folderDraft === null ? <div className="drive-row">
          <button className="button outline" type="button" disabled={locked}
            onClick={() => void act(selectFolder)}>{(panel === "bookDrive" ? storageFolder : folder) ? "Đổi thư mục" : "Chọn thư mục Drive"}</button>
          <button className="button outline" type="button" disabled={locked}
            onClick={() => setFolderDraft(book?.title ?? "")}><FolderPlus size={16} /> Tạo thư mục Drive</button>
        </div> : <div className="drive-folder-form">
          <label>Tên thư mục
            <input autoFocus value={folderDraft} maxLength={150} onChange={event => setFolderDraft(event.target.value)}
              onKeyDown={event => {
                if (event.key !== "Enter" || event.nativeEvent.isComposing) return;
                event.preventDefault();
                void createDriveFolder();
              }} />
          </label>
          <small>Thư mục mới sẽ nằm trong Drive của tôi.</small>
          <div className="drive-row">
            <button className="button outline" type="button" onClick={() => setFolderDraft(null)}>Hủy tạo</button>
            <button className="button primary" type="button" disabled={!folderDraft.trim()}
              onClick={() => void createDriveFolder()}>Tạo và liên kết</button>
          </div>
        </div>}
      </>}
    </>;
  }

  function updateUpload(row: UploadRow) {
    setEntryFiles((files) => files.map((item) => item.key === row.key ? row : item));
  }

  function movePhoto(index: number, offset: -1 | 1) {
    const order = orderedPhotos.map(photo => photo.key);
    const next = index + offset;
    if (next < 0 || next >= order.length) return;
    [order[index], order[next]] = [order[next], order[index]];
    setPhotoOrder(order);
  }

  function attachFiles(files: FileList | null) {
    if (!files?.length || busy) return;
    if (total + files.length > 12) {
      setProblem("Bạn có thể thêm tối đa 12 ảnh mỗi lần.");
      return;
    }
    const selected = Array.from(files);
    if (selected.some(file => !imageTypes.split(",").includes(file.type) || !file.size || file.size > 25 * 1024 * 1024)) {
      setProblem("Chọn ảnh JPG, PNG, WebP, AVIF hoặc GIF, mỗi ảnh tối đa 25 MB.");
      return;
    }
    const rows: UploadRow[] = selected.map(file => ({ key: crypto.randomUUID(), file, status: "waiting" }));
    setProblem("");
    setEntryFiles(current => [...current, ...rows]);
  }

  async function uploadOne(row: UploadRow) {
    const { key, file } = row;
    updateUpload({ key, file, status: "uploading" });
    try {
      const id = cloud && book
        ? await uploadBookPhoto(book.id, entryDay, key, file)
        : await upload(file, folder!);
      updateUpload({ key, file, status: "uploaded", id });
      return id;
    } catch (error) {
      updateUpload({ key, file, status: "failed", message: error instanceof TypeError ? "Mất kết nối khi tải ảnh. Hãy thử lại." : errorText(error) });
      return undefined;
    }
  }

  async function retryUpload(row: UploadRow) {
    if (busy || (cloud ? !storageFolder : !folder)) return;
    await act(async () => {
      if (!cloud && !connected()) throw new Error("Hãy kết nối lại Drive, sau đó thử lại ảnh này.");
      setTransfer("upload");
      try { await uploadOne(row); }
      finally { setTransfer(null); }
    });
  }

  async function saveEntry(event: FormEvent<HTMLFormElement>) {
    event.preventDefault();
    if (!book || !editable || busy || failed || folderDraft !== null) return;
    const data = new FormData(event.currentTarget);
    const day = entryDay;
    const note = String(data.get("note")).trim();
    const previous = entries.find((item) => item.day === day);
    const updateNote = note !== (previous?.note ?? "");
    const updateDecoration = JSON.stringify(decoration) !== JSON.stringify(entryDecoration(previous?.theme ?? null, previous?.decoration));
    await act(async () => {
      if (!note && !total && !previous?.photos.some((photo) => !removed.includes(photo.id))) {
        throw new Error("Hãy giữ lại ít nhất một ảnh hoặc ghi chú cho ngày này.");
      }
      if (!updateNote && !updateDecoration && !total && !removed.length && !photoOrder.length) {
        setPanel(null);
        return;
      }
      if (total > 12) throw new Error("Mỗi lần có thể thêm tối đa 12 ảnh.");
      if (total && (cloud ? !storageFolder : !folder)) throw new Error("Chủ sổ cần thiết lập thư mục Drive trước khi lưu ảnh.");
      const pending = entryFiles.filter((row) => row.status !== "uploaded");
      if (!cloud && pending.length && !connected()) throw new Error("Hãy kết nối lại Drive để tải các ảnh đang chờ.");
      const uploadedByKey = new Map(picked.map(item => ["drive:" + item.id, item.id]));
      for (const row of entryFiles) if (row.status === "uploaded") uploadedByKey.set(row.key, row.id);
      if (pending.length) setTransfer("upload");
      for (let start = 0; start < pending.length; start += 2) {
        const batch = pending.slice(start, start + 2);
        const results = await Promise.all(batch.map(row => uploadOne(row)));
        results.forEach((id, index) => { if (id) uploadedByKey.set(batch[index].key, id); });
      }
      if (uploadedByKey.size !== total) {
        setTransfer(null);
        return;
      }
      setTransfer("save");
      if (cloud && user) {
        if (total || photoOrder.length) {
          const ids = orderedPhotos.flatMap(photo => uploadedByKey.get(photo.key) ?? []);
          const order = orderedPhotos.map(photo => uploadedByKey.get(photo.key) ?? photo.key);
          await saveCloudBookDriveEntry(book.id, day, updateNote ? note : null, ids, removed, order, updateDecoration ? decoration : undefined);
        }
        else await saveCloudEntry(book.id, day, updateNote ? note : null, null, [], removed, updateDecoration ? decoration : undefined);
        setPageIndex([...new Set([...entries.map((item) => item.day), day])].sort().indexOf(day));
        setRevision((value) => value + 1);
      } else {
        const state = await changeDemo((current) => ({
          ...current, books: current.books.map((item) => {
            if (item.id !== book.id) return item;
            const previous = item.entries.find((page) => page.day === day);
            const kept = (previous?.photos ?? []).filter((photo) => !removed.includes(photo.id));
            const existingById = new Map(kept.map(photo => [photo.id, photo]));
            const shown = new Set<string>();
            const photos = orderedPhotos.flatMap(draft => {
              const file = uploadedByKey.get(draft.key);
              const url = "drive:" + folder?.account + ":" + file;
              const photo = file
                ? kept.find(existing => existing.url === url) ?? { id: crypto.randomUUID(), url }
                : existingById.get(draft.key);
              if (!photo || shown.has(photo.url)) return [];
              shown.add(photo.url);
              return [photo];
            });
            const updated = {
              id: previous?.id ?? crypto.randomUUID(), day, note: updateNote ? note : previous?.note ?? "",
              photos: [...photos, ...kept.filter(photo => !shown.has(photo.url))],
              theme: updateDecoration ? decoration.theme : previous?.theme,
              decoration: updateDecoration ? decoration : previous?.decoration,
            };
            return { ...item, entries: [...item.entries.filter((page) => page.day !== day), updated].sort((a, b) => a.day.localeCompare(b.day)) };
          }),
        }));
        setDemo(state);
        setPageIndex(state.books.find((item) => item.id === book.id)?.entries.findIndex((item) => item.day === day) ?? 0);
      }
      setPanel(null);
      notify("Đã lưu kỷ niệm.");
    });
    setTransfer(null);
  }

  async function createInvite(event: FormEvent<HTMLFormElement>) {
    event.preventDefault();
    if (!book) return;
    const data = new FormData(event.currentTarget);
    const role = data.get("role") === "editor" ? "editor" : "viewer";
    await act(async () => {
      if (cloud) { setIssued(await makeCloudInvite(book.id, role)); return; }
      const token = crypto.randomUUID().replaceAll("-", "").toUpperCase().slice(0, 12);
      setDemo(await changeDemo((state) => ({
        ...state, codes: { ...state.codes, [token]: { bookId: book.id, title: book.title, owner: book.owner, role } },
      })));
      setIssued(token);
    });
  }

  async function join(event: FormEvent<HTMLFormElement>) {
    event.preventDefault();
    const token = code.trim().toUpperCase();
    await act(async () => {
      const found = cloud ? await peekCloudInvite(token) : demoInvitation(demo, token);
      if (!found) throw new Error("Mã mời không hợp lệ hoặc đã được xử lý.");
      if (!cloud && books.some((item) => item.id === found.bookId)) {
        throw new Error("Cuốn sổ này đã có trên giá sách của bạn.");
      }
      setCode(token);
      setInvitation(found);
    });
  }

  async function answer(accepted: boolean) {
    if (!invitation) return;
    await act(async () => {
      if (cloud && user) {
        await answerCloudInvite(code, accepted);
        if (accepted) await refresh(user);
      } else {
        setDemo(await changeDemo((state) => joinDemo(state, code, accepted)));
      }
      if (accepted) {
        choose("");
        notify("Cuốn sổ đã có ở ngăn Sổ được mời.");
      } else notify("Đã từ chối lời mời.");
      setPanel(null);
    });
  }

  async function googleLogin(withDrive = true) {
    if (signingIn) return;
    setNotice(null);
    setSigningIn(true);
    try { await signInWithGoogle(withDrive, user?.email); }
    catch (error) { notify(errorText(error), "error"); }
    finally { setSigningIn(false); }
  }

  function showPhoto(i: number) {
    setAlbumIndex(i);
    open("album");
  }

  const ownerBooks = books.filter((item) => item.role === "owner");
  const sharedBooks = books.filter((item) => item.role !== "owner");
  const panels: Record<Panel, string> = {
    new: "Tạo sổ kỷ niệm", editBook: "Sửa thông tin sổ", cover: "Đổi bìa", entry: "Thêm kỷ niệm", edit: "Sửa kỷ niệm", invite: "Mời vào sổ",
    join: "Nhập mã mời", album: "Album kỷ niệm", account: "Tài khoản",
    deleteBook: "Xóa sổ", deleteEntry: "Xóa ngày kỷ niệm",
    members: "Quản lý thành viên", leaveBook: "Rời khỏi sổ", bookDrive: "Thư mục lưu ảnh",
  };
  const allowed = ready && (!cloud || user);
  const signedOut = Boolean(cloud && !user);
  const signInLabel = signingIn ? "Đang mở Google…" : "Đăng nhập";
  function renderSpread(page: Entry, position: number, outgoing: boolean) {
    const theme = isEntryTheme(page.theme) ? page.theme : null;
    const currentDraft = !outgoing && stickerDraft?.pageId === page.id ? stickerDraft.decoration : undefined;
    const style = currentDraft ?? entryDecoration(theme, page.decoration);
    const { background } = style;
    const editing = currentDraft ? { selected: selectedSticker, select: setSelectedSticker, move: moveSticker, drag: stickerDrag, busy } : undefined;
    const photoCount = page.photos.length;
    const hasPhotos = photoCount > 0;
    const hasNote = Boolean(page.note?.trim());
    const marginCount = Math.min(3, Math.max(1, photoCount - 1));
    const marginPhotos = page.photos.slice(0, marginCount);
    const albumPhotos = page.photos.slice(marginCount, marginCount + 2);
    const port = (photo: Photo, i: number) => <button className="photo-button" key={photo.id} onClick={() => showPhoto(i)} aria-label={"Mở ảnh " + (i + 1)}>
      <Picture photo={photo} alt={"Kỷ niệm ngày " + page.day + ", ảnh " + (i + 1)} />
    </button>;

    return <div key={page.id + ":" + driveSession} className={outgoing ? "spread outgoing" : "spread incoming"} inert={outgoing} data-background={background}>
      <article className="paper paper-left journal-writing-page" data-background={background} data-has-photos={hasPhotos} data-has-note={hasNote}>
        <div className="date-line">
          <span className="day-number">{page.day.slice(-2)}</span>
          <div><strong>{shortMonth(page.day)}, {page.day.slice(0, 4)}</strong><span>{dateLabel(page.day, { weekday: "long" })}</span></div>
          {editable && !editingStickers && <button className="edit-day" aria-label="Sửa ngày này" title="Sửa ngày này"
            disabled={!allowed} onClick={() => open("edit")}>
            <Pencil size={16} /><span>Sửa</span>
          </button>}
        </div>
        {theme && <ThemeStamps theme={theme} placement="upper" decoration={style} editing={editing}
          onEdit={editable && allowed && !editingStickers && !outgoing && style.stickers.some(Boolean) ? () => startStickerEdit(page) : undefined} />}
        <div className="journal-page-content">
          <section className="journal-writing" aria-label="Ghi chú trong ngày">
            <h2>Ghi chú</h2>
            <div className="note journal-note" role="region" aria-label="Nội dung ghi chú" tabIndex={hasNote ? 0 : undefined}>
              {hasNote ? page.note : "Chưa có ghi chú cho ngày này."}
            </div>
          </section>
          {hasPhotos && <div className="journal-photo-margin" aria-label="Ảnh bên lề">
            {marginPhotos.map((photo, index) => port(photo, index))}
          </div>}
        </div>
      </article>
      <article className="paper paper-right" aria-label="Ảnh của ngày" data-background={background}>
        <span className="bookmark" aria-hidden="true">{String(position + 1).padStart(2, "0")}</span>
        <div className="page-label"><ImageIcon size={16} /> Ảnh trong ngày</div>
        {albumPhotos.length > 0 && <div className="strip journal-album-photos">
          {albumPhotos.map((photo, i) => port(photo, i + marginCount))}
        </div>}
        {!albumPhotos.length && <div className="lined-page"><BookOpen size={32} strokeWidth={1.15} /></div>}
        {theme && <ThemeStamps theme={theme} placement="lower" decoration={style} editing={editing} />}
        {hasPhotos && <button className="gallery-button" onClick={() => showPhoto(0)}><span><ImageIcon size={17} /> Xem tất cả {photoCount} ảnh</span><ArrowRight size={17} /></button>}
        {hasPhotos && hasNote && <details className="journal-mobile-note">
          <summary><span><BookOpen size={16} /> Ghi chú</span><ChevronDown size={16} /></summary>
          <p>{page.note}</p>
        </details>}
      </article>
    </div>;
  }

  if (!mounted || !ready) return <main className="app-boot"><ReaderSkeleton label="Đang mở Sổ Kỷ Niệm" /></main>;
  const PanelIcon = panel ? panelIcons[panel] : null;
  return <div className="shell">
    <a className="skip-link" href="#main-content">Đến nội dung</a>
    <header className="topbar">
      <div className="brand"><span className="brand-icon" aria-hidden="true"><BookHeart size={22} strokeWidth={1.7} /></span><span>Sổ Kỷ Niệm</span></div>
      <div className="top-actions">
        {!cloud && !connected() && entries.some((page) => page.photos.some((photo) => photo.url.startsWith("drive:"))) &&
          <button className="button outline" disabled={busy} onClick={() => void linkDrive().catch(error => notify(errorText(error), "error"))}>Kết nối Drive</button>}
        {!signedOut && <button className="button quiet invite-code-button" disabled={!allowed} onClick={() => open("join")}><MailOpen size={16} /> <span>Nhập mã mời</span></button>}
        {cloud && user ? <button className="button outline account-button" onClick={() => open("account")}>
          <UserRound size={17} /> Tài khoản
        </button> : hasCloud && <button className={cloud ? "button primary" : "button quiet"}
          disabled={signingIn} onClick={() => void googleLogin()}>{signInLabel}</button>}
      </div>
    </header>

    <div className={"workspace " + (signedOut ? "welcome-workspace" : book ? "reader-workspace" : "room-workspace")}>
      <main id="main-content" tabIndex={-1} className="main" data-enter ref={mainContent}>
        {book ? <>
          <div className="reader-utility">
          <button className="button quiet room-return" type="button" onClick={() => choose("")}><ArrowLeft size={17} /> Phòng đọc</button>
          <button className="compact-book-info button quiet" type="button" aria-controls="reader-book-info"
            aria-expanded={showBookInfo} onClick={() => setShowBookInfo(!showBookInfo)}>Thông tin sổ</button>
                {allowed && <details className="book-menu" key={book.id} ref={bookMenu}>
                  <summary className="icon-button" ref={bookMenuTrigger} aria-label="Tùy chọn sổ" title="Tùy chọn sổ">
                    <NotebookTabs size={19} strokeWidth={1.7} aria-hidden="true" />
                    <span className="book-menu-label">Tùy chọn</span>
                    <ChevronDown className="book-menu-chevron" size={13} aria-hidden="true" />
                  </summary>
                  <div className="book-menu-options">
                    {owned ? <>
                      <button type="button" onClick={() => open("editBook", bookMenuTrigger.current)}><Pencil size={16} /> Sửa thông tin</button>
                      <button type="button" onClick={() => open("cover", bookMenuTrigger.current)}><BookHeart size={16} /> Đổi bìa</button>
                      <button type="button" onClick={() => open("members", bookMenuTrigger.current)}><UsersRound size={16} /> Quản lý thành viên</button>
                      {cloud && <button type="button" onClick={() => open("bookDrive", bookMenuTrigger.current)}><FolderOpen size={16} /> Thư mục lưu ảnh</button>}
                      {entry && <button className="reader-delete-day" type="button" disabled={editingStickers} aria-label="Xóa ngày kỷ niệm"
                        onClick={() => open("deleteEntry", bookMenuTrigger.current)}><Trash2 size={16} /> Xóa ngày đang xem</button>}
                      <button type="button" onClick={() => open("deleteBook", bookMenuTrigger.current)}><Trash2 size={16} /> Xóa sổ</button>
                    </> : <button type="button" onClick={() => open("leaveBook", bookMenuTrigger.current)}><LogOut size={16} /> Rời khỏi sổ</button>}
                  </div>
                </details>}
          </div>
          <div className="book-header" id="reader-book-info" data-expanded={showBookInfo}>
            <div>
              <div className="book-meta" data-access={book.role !== "owner" ? roles[book.role] : undefined}><LockKeyhole size={14} /> {book.role === "owner" ? "Sổ cá nhân" : roles[book.role]}{book.role !== "owner" && book.owner ? <> <span aria-hidden="true" /> Từ {book.owner}</> : null} <span aria-hidden="true" /> {entries.length} ngày kỷ niệm</div>
              <div className="book-title-row">
                <h1>{book.title}</h1>

              </div>
              {book.description && <p>{book.description}</p>}
            </div>
            <div className="book-actions">
              {editable && <button className="button primary" disabled={!allowed} onClick={() => open("entry")}><Plus size={18} /> Thêm kỷ niệm</button>}
              {owned && <button className="button outline" disabled={!allowed} onClick={() => open("invite")}><MailOpen size={17} /> Mời vào sổ</button>}
            </div>
          </div>

          {entry ? <div className="reading-desk">
            {editingStickers && stickerDraft?.decoration.theme && <div className="sticker-tools" ref={stickerTools} aria-label="Chỉnh sticker">
              <div className="sticker-tools-head">
                <h2>Sửa sticker</h2>
                <button className="button outline" type="button" disabled={busy} onClick={() => { setStickerDraft(undefined); setProblem(""); }}>Hủy</button>
                <button className="button primary" type="button" disabled={busy} onClick={() => void saveStickers()}>{busy ? "Đang lưu…" : "Lưu sticker"}</button>
              </div>
              {selectedSticker === null ? <p>Chạm sticker để chỉnh, hoặc kéo sang góc khác.</p> :
                <div className="sticker-tools-adjustments">
                  <strong>{stickerNames[stickerDraft.decoration.theme][selectedSticker]}</strong>
                  <label>Kích thước <span>{stickerDraft.decoration.transforms[selectedSticker][0]}%</span>
                    <input type="range" aria-label="Kích thước" min={65} max={135} step={5} value={stickerDraft.decoration.transforms[selectedSticker][0]}
                      disabled={busy} onChange={(event) => adjustSticker(0, Number(event.target.value))} />
                  </label>
                  <label>Góc xoay <span>{stickerDraft.decoration.transforms[selectedSticker][1]}°</span>
                    <input type="range" aria-label="Góc xoay" min={-180} max={180} step={15} value={stickerDraft.decoration.transforms[selectedSticker][1]}
                      disabled={busy} onChange={(event) => adjustSticker(1, Number(event.target.value))} />
                  </label>
                </div>}
              {problem && <p className="form-error" role="alert">{problem}</p>}
            </div>}
            <nav className="book-nav" aria-label="Lật trang">
              <button className="button outline page-step" aria-label="Trang trước" disabled={editingStickers || index === 0} onClick={() => flip(-1)}><ChevronLeft size={19} /><span>Trang trước</span></button>
              <div className="page-jump"><CalendarDays size={16} /><label className="sr-only" htmlFor="page-jump">Chọn ngày</label>
                <select id="page-jump" value={index} disabled={editingStickers} onChange={(event) => flip(Number(event.target.value) - index)}>
                  {entries.map((item, i) => <option key={item.id} value={i}>{dateLabel(item.day, { dateStyle: "medium" })} · {i + 1}/{entries.length}</option>)}
                </select>
              </div>
              <button className="button outline page-step" aria-label="Trang sau" disabled={editingStickers || index === entries.length - 1} onClick={() => flip(1)}><span>Trang sau</span><ChevronRight size={19} /></button>

            </nav>
            <div className="archive-reader">
            <nav className="archive-dates" aria-label="Các ngày trong sổ">
              <h2>Dòng thời gian</h2>
              <ol ref={timeline}>
                {entries.map((item, dayIndex) => {
                  const current = dayIndex === index;
                  const fullDate = dateLabel(item.day, { day: "numeric", month: "short", year: "numeric" });
                  const summary = item.photos.length
                    ? `${item.photos.length} ảnh${item.note?.trim() ? " · Có ghi chú" : ""}`
                    : "Ghi chú";
                  return <li key={item.id}>
                    <button type="button" aria-current={current ? "date" : undefined}
                      aria-label={`${fullDate} · ${summary}`}
                      disabled={editingStickers} onClick={() => { if (!current) flip(dayIndex - index); }}>
                      <span className="archive-timeline-dot" aria-hidden="true" />
                      <span className="archive-timeline-label" aria-hidden="true">
                        <strong>{dateLabel(item.day, { day: "numeric", month: "short" })}</strong>
                        <span className="archive-timeline-details">
                          <strong>{fullDate}</strong>
                          <small>{summary}</small>
                        </span>
                      </span>
                    </button>
                  </li>;
                })}
              </ol>
            </nav>
            <section className={"notebook" + (entries.some((page) => isEntryTheme(page.theme)) ? " has-themed-pages" : "") +
              (editingStickers ? " sticker-editing" : "")} aria-label="Trang kỷ niệm" data-visual ref={stickerDrag.surface}
              onTouchStart={(event) => { if (!editingStickers) { const touch = event.touches[0]; swipe.current = { x: touch.clientX, y: touch.clientY }; } }}
              onTouchCancel={() => { swipe.current = null; }}
              onTouchEnd={(event) => finishSwipe(event, flip)}>

              <div className={"binding " + (turn?.direction ?? "")}
                onAnimationEnd={(event) => {
                  if (event.animationName === "finish-turn") setTurn(null);
                }}>
                {turn && entries[turn.from] && renderSpread(entries[turn.from], turn.from, true)}
                {renderSpread(entry, index, false)}
                {turn && <span key={"shadow-" + entry.id} className="turn-shadow" aria-hidden="true" />}
              </div>
            </section>
            </div>
            {editingStickers && stickerDraft?.decoration.theme && stickerDrag.ghost && createPortal(<div className="sticker-ghost"
              data-theme={stickerDraft.decoration.theme} style={{ left: stickerDrag.ghost.x, top: stickerDrag.ghost.y }}>
              <Sticker theme={stickerDraft.decoration.theme} index={stickerDrag.ghost.index} transform={stickerDraft.decoration.transforms[stickerDrag.ghost.index]} />
            </div>, document.body)}

          </div> : loadingPages ? <div className="reading-desk"><ReaderSkeleton label="Đang đọc các trang sổ" /></div> :
            <section className="empty-book"><BookOpen size={36} strokeWidth={1.3} /><h2>Trang đầu tiên</h2>
              <p>{editable ? "Thêm ảnh hoặc ghi chú để bắt đầu cuốn sổ này." : "Cuốn sổ chưa có kỷ niệm nào."}</p>
            </section>}
        </> : signedOut ? <section className="welcome">
          <div className="welcome-copy">
            <h1>Sổ ảnh<br />của bạn.</h1>
            <p>Xếp ảnh và ghi chú theo ngày. Mở lại từng trang hoặc mời người thân cùng góp ảnh.</p>
            <div className="welcome-actions">
              <button className="button primary" disabled={signingIn} onClick={() => void googleLogin()}>{signingIn ? signInLabel : "Đăng nhập với Google"} <ArrowRight size={18} /></button>
              <a className="button outline" href="/?local=1">Xem sổ mẫu <BookOpen size={17} /></a>
              <button className="button quiet" type="button" disabled={signingIn} onClick={() => void googleLogin(false)}>Chỉ đăng nhập</button>
            </div>
            <a className="welcome-privacy" href="/quyen-rieng-tu">Quyền riêng tư</a>
          </div>
          <div className="welcome-book" aria-hidden="true">
            <div className="welcome-leaf"><img src="/demo/forest.jpg" alt="" /></div>
            <div className="welcome-leaf"><img src="/demo/lake.jpg" alt="" /></div>
            <div className="welcome-photo-inset"><img src="/demo/morning.jpg" alt="" /></div>
          </div>
        </section> : <ReadingRoom own={ownerBooks} shared={sharedBooks} loading={booksLoading} onCreate={() => open("new")} onRead={choose} />}
      </main>
    </div>
    {notice && !panel && <div className={"toast toast-" + notice.tone} role={notice.tone === "error" ? "alert" : "status"}>
      {notice.tone === "error" ? <CircleAlert size={21} /> : <Check size={21} />}
      <span>{notice.text}</span>
      <button className="icon-button" aria-label="Đóng thông báo" onClick={() => setNotice(null)}><X size={17} /></button>
    </div>}

    <dialog ref={dialog} className={panel === "album" ? "album-dialog" : panel === "entry" || panel === "edit" ? "entry-dialog" : "stationery-dialog"} aria-labelledby="dialog-title"
      onCancel={(event) => { event.preventDefault(); close(); }}
      onClose={() => { if (!panel) opener.current?.focus(); }}
      onClick={(event) => { if (event.target === event.currentTarget && panel !== "entry" && panel !== "edit") close(); }}>
      {panel && PanelIcon && <div className="dialog-inner" key={panel}>
        <div className="dialog-head">
          <div className="dialog-heading">
            <span className="dialog-mark" aria-hidden="true"><PanelIcon size={21} strokeWidth={1.7} /></span>
            <div><h2 id="dialog-title">{panels[panel]}</h2>
              {(panel === "entry" || panel === "edit" || panel === "invite" || panel === "members" || panel === "cover") && <p>{book?.title}</p>}
              {panel === "album" && entry && <p>{dateLabel(entry.day, { dateStyle: "long" })}</p>}
            </div>
          </div>
          <button className="icon-button" type="button" disabled={busy} aria-label="Đóng" onClick={close}><X size={20} /></button>
        </div>
        {problem && <div className="form-error" role="alert"><CircleAlert size={18} /><span>{problem}</span></div>}
        {notice && panel !== "entry" && panel !== "edit" && <p className="entry-message" role="status"><Check size={17} />{notice.text}</p>}
        {owned && panel === "bookDrive" && <fieldset className="drive-box" disabled={busy}>
          <p>{storageFolder ? `Đang lưu ảnh mới vào “${storageFolder}”.` : "Cấp quyền Google Drive để tự tạo thư mục cho cuốn sổ này."}</p>
          {!storageFolder && <button className="button primary" type="button" disabled={signingIn} onClick={() => void googleLogin()}>Cấp quyền Google Drive</button>}
          {driveFolderFields()}
        </fieldset>}
        {owned && panel === "members" && <div className="member-panel">
          {!cloud ? <p className="form-hint">Danh sách thành viên có trong sổ trực tuyến.</p> :
            members === null ? busy ? <div className="member-loading" role="status"><LoaderCircle size={18} className="spinner" /> Đang tải danh sách…</div> :
              <button className="button outline" type="button" onClick={() => void loadMembers()}>Tải lại danh sách</button> :
              members.length === 0 ? <p className="member-empty">Chưa có ai tham gia cuốn sổ này.</p> :
                <ul className="member-list">
                  {members.map((member) => <li key={member.id}>
                    <div className="member-row">
                      <span className="member-initial" aria-hidden="true">{Array.from(member.name)[0]?.toLocaleUpperCase("vi")}</span>
                      <strong>{member.name}</strong>
                      <select aria-label={"Quyền của " + member.name} value={member.role} disabled={busy || Boolean(removingMember)}
                        onChange={(event) => void changeMember(member, event.target.value === "editor" ? "editor" : "viewer")}>
                        <option value="viewer">{roles.viewer}</option><option value="editor">{roles.editor}</option>
                      </select>
                      <button type="button" className="icon-button member-remove" disabled={busy || Boolean(removingMember)}
                        aria-label={"Gỡ " + member.name} title="Gỡ khỏi sổ" onClick={() => { setProblem(""); setNotice(null); setRemovingMember(member); }}><X size={17} /></button>
                    </div>
                    {removingMember?.id === member.id && <div className="member-confirm">
                      <p>Gỡ <strong>{member.name}</strong> khỏi sổ? Người này sẽ cần mã mời mới để tham gia lại.</p>
                      <div className="dialog-actions">
                        <button className="button outline" type="button" disabled={busy} onClick={() => { setProblem(""); setRemovingMember(undefined); }}>Hủy</button>
                        <button className="button danger" type="button" disabled={busy} onClick={() => void changeMember(member, null)}>
                          {busy ? "Đang gỡ…" : "Gỡ thành viên"}
                        </button>
                      </div>
                    </div>}
                  </li>)}
                </ul>}
        </div>}
        {owned && (panel === "deleteBook" || panel === "deleteEntry" && entry) && <div className="delete-confirm">
          <p className="delete-subject">{panel === "deleteBook" ? book.title : dateLabel(entry.day, { dateStyle: "full" })}</p>
          <p>{panel === "deleteBook" ? "Tất cả ngày kỷ niệm và quyền truy cập của người được mời sẽ bị xóa." : "Ghi chú và ảnh gắn vào ngày này sẽ bị gỡ khỏi sổ."}</p>
          <p className="form-hint">Thao tác này không thể hoàn tác. Tệp ảnh gốc trên Google Drive vẫn được giữ.</p>
          <div className="dialog-actions">
            <button className="button outline" type="button" disabled={busy} onClick={close}>Hủy</button>
            <button className="button danger" type="button" disabled={busy} onClick={() => void removeSelection()}>
              {busy ? <LoaderCircle size={17} className="spinner" /> : <Trash2 size={17} />}
              {busy ? "Đang xóa…" : panel === "deleteBook" ? "Xóa sổ" : "Xóa ngày"}
            </button>
          </div>
        </div>}
        {panel === "leaveBook" && book && !owned && <div className="delete-confirm">
          <p className="delete-subject">{book.title}</p>
          <p>Cuốn sổ sẽ biến mất khỏi giá sách của bạn. Chủ sổ và các thành viên khác vẫn có thể mở sổ.</p>
          {cloud && <p className="form-hint">Bạn cần mã mời mới để tham gia lại.</p>}
          <div className="dialog-actions">
            <button className="button outline" type="button" disabled={busy} onClick={close}>Hủy</button>
            <button className="button danger" type="button" disabled={busy} onClick={() => void removeSelection()}>
              {busy ? <LoaderCircle size={17} className="spinner" /> : <LogOut size={17} />}
              {busy ? "Đang rời sổ…" : "Rời khỏi sổ"}
            </button>
          </div>
        </div>}
        {panel === "cover" && book && owned && <form className="book-cover-form" onSubmit={saveCover}>
          <div className="cover-workbench">
            <BookCover color={coverColor} path={coverMode === "image" ? coverImage?.thumbnail ?? book.coverPath : null} preview />
            <div className="cover-controls">
              <div className="cover-modes" aria-label="Kiểu bìa">
                <button className="button outline" type="button" aria-pressed={coverMode === "color"} disabled={busy}
                  onClick={() => { setCoverMode("color"); setFolderDraft(null); setProblem(""); }}>Màu bìa</button>
                <button className="button outline" type="button" aria-pressed={coverMode === "image"} disabled={busy}
                  onClick={() => { setCoverMode("image"); setProblem(""); }}>Ảnh bìa</button>
              </div>
              {coverMode === "color" ? <>
                <div className="cover-swatches" aria-label="Màu bìa">
                  {Object.keys(bookCoverColors).filter(isBookCoverColor).map((color) => <button key={color} type="button"
                    className="cover-swatch" data-cover-color={color} aria-label={bookCoverColors[color]} title={bookCoverColors[color]}
                    aria-pressed={coverColor === color} disabled={busy} onClick={() => setCoverColor(color)}>
                    {coverColor === color && <Check size={18} />}
                  </button>)}
                </div>
                <p className="form-hint">{bookCoverColors[coverColor]}</p>
              </> : <p className="form-hint">{coverImage?.name ?? (book.coverPath ? "Ảnh bìa hiện tại" : "Chọn ảnh từ thư mục Drive của sổ.")}</p>}
            </div>
          </div>
          {coverMode === "image" && <fieldset className="drive-box cover-drive" disabled={busy}>
            <legend>Ảnh bìa từ Google Drive</legend>
            {driveFolderFields()}
            {linked && folderDraft === null && <div className="drive-sources">
              <button className="button outline" type="button" onClick={() => void act(async () => {
                const [photo] = await chooseImages(dialog.current!, linked, false);
                if (photo) setCoverImage({ name: photo.name, thumbnail: await coverThumbnail(await downloadDriveImage(photo.id, linked.account)) });
              })}><ImagePlus size={17} /> Chọn ảnh trên Drive</button>
              {linked.writable && <label className="file-label"><Upload size={17} /> Tải ảnh từ thiết bị
                <input type="file" name="cover-file" accept={imageTypes} onChange={(event) => {
                  const file = event.currentTarget.files?.[0];
                  event.currentTarget.value = "";
                  if (file) void act(async () => setCoverImage({ name: file.name, file, thumbnail: await coverThumbnail(file) }));
                }} />
              </label>}
            </div>}
            <small>Ảnh gốc ở Drive. Người có quyền mở sổ sẽ thấy ảnh bìa.</small>
          </fieldset>}
          <div className="dialog-actions">
            <button className="button outline" type="button" disabled={busy} onClick={close}>Hủy</button>
            <button className="button primary" disabled={busy || folderDraft !== null || (coverMode === "image" && !coverImage && !book.coverPath)}>
              {busy ? "Đang xử lý…" : "Lưu bìa"}
            </button>
          </div>
        </form>}
        {(panel === "new" || panel === "editBook" && owned) && <form className="cover-form" onSubmit={saveBook}>
          <label>Tên sổ<input name="title" required maxLength={80} defaultValue={panel === "editBook" ? book?.title : ""} placeholder="Ví dụ: Những ngày ở Đà Lạt" /></label>
          <label><span>Mô tả <small>(không bắt buộc)</small></span><input name="description" maxLength={200} defaultValue={panel === "editBook" ? book?.description : ""} /></label>
          {panel === "new" ? <button className="button primary" disabled={busy}>{busy ? "Đang tạo…" : "Tạo sổ"}</button> :
            <div className="dialog-actions">
              <button className="button outline" type="button" disabled={busy} onClick={close}>Hủy</button>
              <button className="button primary" disabled={busy}>{busy ? "Đang lưu…" : "Lưu thông tin"}</button>
            </div>}
        </form>}
        {(panel === "entry" || panel === "edit") && <form className="entry-form" onSubmit={saveEntry}>
          <div className="entry-fields">
            <div className="entry-writing">
              <div className="entry-date-line">
                <span className="entry-day-number" aria-hidden="true">{entryDay.slice(-2)}</span>
                {panel === "edit" ? <p className="edit-date">{dateLabel(entryDay, { dateStyle: "full" })}</p> :
                  <label>Ngày kỷ niệm<input type="date" name="day" required value={entryDay} disabled={busy || Boolean(cloud && entryFiles.some(row => row.status !== "waiting"))} onChange={(event) => selectEntryDay(event.target.value)} /></label>}
              </div>
              <label className="entry-note"><span>Ghi chú <small>(không bắt buộc)</small></span><textarea key={entryDay} name="note" maxLength={4000} rows={5} readOnly={busy}
                defaultValue={entries.find((item) => item.day === entryDay)?.note ?? ""} placeholder="Hôm nay, mình muốn nhớ…" /></label>
              <EntryDecoration key={entryDay} value={decoration} onChange={setDecoration} disabled={busy} />
            </div>

            <div className="entry-media">
              <h3 className="media-heading"><ImageIcon size={18} aria-hidden="true" /> Ảnh trên trang</h3>
              <fieldset className="drive-box" disabled={busy}>
                <legend className="sr-only">Nguồn ảnh</legend>
                {cloud ? <p className="form-hint">{storageFolder
                  ? `Ảnh mới sẽ lưu vào Drive của chủ sổ · ${storageFolder}`
                  : storageFolder === undefined ? "Đang kiểm tra thư mục Drive…" : owned
                    ? "Mở Tài khoản → Cấp quyền Google Drive để tự thiết lập thư mục."
                    : "Chủ sổ chưa thiết lập thư mục Drive."}</p> : driveFolderFields(total > 0)}
                {(cloud ? storageFolder : linked) && folderDraft === null && <>
                  <div className="drive-sources">
                    {cloud && !connected() && driveConfigured && <button className="button outline" type="button" onClick={() => void act(async () => {
                      await connect();
                      setDriveSession(value => value + 1);
                    })}>Kết nối để chọn ảnh trên Drive</button>}
                    {(cloud ? connected() : linked) && <button className="button outline" type="button" onClick={() => void act(async () => {
                      if (cloud) {
                        const source = await chooseFolder(dialog.current!);
                        if (!source) return;
                        const items = await chooseImages(dialog.current!, source);
                        if (items.length + total > 12) throw new Error("Bạn có thể chọn tối đa 12 ảnh mỗi lần.");
                        const rows = await Promise.all(items.map(async (item): Promise<UploadRow> => {
                          const bytes = await downloadDriveImage(item.id, source.account);
                          return { key: crypto.randomUUID(), file: new File([bytes], item.name, { type: bytes.type }), status: "waiting" };
                        }));
                        setEntryFiles(current => [...current, ...rows]);
                        return;
                      }
                      if (!linked) return;
                      const items = await chooseImages(dialog.current!, linked);
                      if (items.length + entryFiles.length > 12) throw new Error("Bạn có thể chọn tối đa 12 ảnh mỗi lần.");
                      if (items.length) setPicked([...new Map(items.map((item) => [item.id, item])).values()]);
                    })}><ImagePlus size={17} /> Chọn ảnh trên Drive</button>}
                    {cloud || linked && linked.writable ? <label
                      className={"file-label photo-drop" + (dropActive ? " photo-drop-active" : "")}
                      onDragOver={event => {
                        if (!event.dataTransfer.types.includes("Files")) return;
                        event.preventDefault();
                        event.dataTransfer.dropEffect = busy ? "none" : "copy";
                        if (!busy) setDropActive(true);
                      }}
                      onDragLeave={event => {
                        if (!(event.relatedTarget instanceof Node && event.currentTarget.contains(event.relatedTarget))) setDropActive(false);
                      }}
                      onDrop={event => {
                        event.preventDefault();
                        setDropActive(false);
                        attachFiles(event.dataTransfer.files);
                      }}
                    ><Upload size={18} /><span><strong>Chọn ảnh từ thiết bị</strong><small>Hoặc thả tối đa 12 ảnh vào đây</small></span>
                      <input type="file" name="photos" accept={imageTypes} multiple onChange={event => {
                        attachFiles(event.currentTarget.files);
                        event.currentTarget.value = "";
                      }} />
                    </label> : <p className="form-hint">Thư mục này chỉ cho phép đọc.</p>}
                  </div>
                  {!cloud && linked && linked.writable && <small>Khi lưu, ảnh từ thiết bị sẽ được tải lên thư mục đã chọn. Người có quyền truy cập thư mục cũng có thể xem ảnh.</small>}
                </>}
              </fieldset>

              {orderedPhotos.length > 0 && <section ref={attachments} className="attachment-list" aria-label="Thứ tự ảnh">
                <h3>Thứ tự ảnh {total > 0 && <span>{uploaded + picked.length}/{total} ảnh mới sẵn sàng</span>}</h3>
                {failed > 0 && <p className="attachment-help" role="status">Thử lại hoặc bỏ ảnh lỗi để lưu kỷ niệm.</p>}
                <ul>
                  {orderedPhotos.map((draft, index) => {
                    const row = draft.kind === "file" ? draft.row : undefined;
                    const name = draft.kind === "existing" ? "Ảnh trên trang" : draft.kind === "drive" ? draft.item.name : draft.row.file.name;
                    const status = row?.status;
                    return <li key={draft.key} className={"attachment-row sortable-photo attachment-" + (status ?? "ready")}>
                      {draft.kind === "existing" ? <div className="attachment-thumb"><Picture photo={draft.photo} alt="" /></div>
                        : row ? <FilePrint file={row.file} />
                        : <span className="attachment-icon" aria-hidden="true"><ImageIcon size={24} /></span>}
                      <div className="attachment-detail">
                        <strong>{name}</strong>
                        {index === 0 && <small>Ảnh đầu tiên trên trang</small>}
                        <span role="status" className={status === "uploaded" ? "upload-success" : undefined}>
                          {status === "waiting" && <><Clock3 size={14} /> Chờ tải lên</>}
                          {status === "uploading" && <><LoaderCircle size={14} className="spinner" /> Đang tải lên Drive</>}
                          {status === "uploaded" && <><Check size={14} /> Đã tải lên Drive</>}
                          {status === "failed" && <><CircleAlert size={14} /> Tải thất bại</>}
                          {draft.kind === "drive" && <><Check size={14} /> Sẵn trên Drive</>}
                        </span>
                        {row?.status === "failed" && <small>{row.message}</small>}
                      </div>
                      <div className="photo-order-actions">
                        {row?.status === "failed" && <button className="icon-button quiet" type="button" disabled={busy}
                          aria-label={"Thử lại " + name} onClick={() => void retryUpload(row)}><RotateCw size={16} /></button>}
                        <button className="icon-button quiet" type="button" disabled={busy || index === 0}
                          aria-label={"Đưa ảnh " + (index + 1) + " lên"} onClick={() => movePhoto(index, -1)}><ArrowUp size={16} /></button>
                        <button className="icon-button quiet" type="button" disabled={busy || index === orderedPhotos.length - 1}
                          aria-label={"Đưa ảnh " + (index + 1) + " xuống"} onClick={() => movePhoto(index, 1)}><ArrowDown size={16} /></button>
                        <button className="icon-button quiet" type="button" disabled={busy} aria-label={"Bỏ ảnh " + (index + 1)} onClick={() => {
                          if (draft.kind === "existing") setRemoved(ids => [...ids, draft.photo.id]);
                          else if (draft.kind === "drive") setPicked(items => items.filter(item => item.id !== draft.item.id));
                          else setEntryFiles(items => items.filter(item => item.key !== draft.key));
                        }}><X size={17} /></button>
                      </div>
                    </li>;
                  })}
                </ul>
              </section>}
              {removed.length > 0 && <div className="form-hint removed-photos">
                <span>{removed.length} ảnh sẽ được gỡ khỏi trang.</span>
                <button className="button outline" type="button" disabled={busy} onClick={() => setRemoved([])}>Hoàn tác</button>
              </div>}
              {notice && <p className="entry-message" role="status"><Check size={17} />{notice.text}</p>}
            </div>
          </div>
          <div className="entry-actions">
            <div className="save-progress" role="status">{transfer === "upload" && `Đã tải ${uploaded}/${entryFiles.length} ảnh`}</div>
            <button className="button outline" type="button" disabled={busy} onClick={close}>Hủy</button>
            <button className="button primary" disabled={busy || failed > 0 || folderDraft !== null}>
              {busy && <LoaderCircle size={17} className="spinner" />}
              {transfer === "upload" ? "Đang tải ảnh…" : transfer === "save" ? "Đang lưu…" : panel === "edit" ? "Lưu thay đổi" : "Lưu kỷ niệm"}
            </button>
          </div>
        </form>}
        {panel === "invite" && (issued ? <div className="invite-result">
          <div className="invite-ticket">
            <input aria-label="Mã mời đã tạo" value={issued} readOnly onFocus={(event) => event.target.select()} />
            <button className="button outline" onClick={() => void act(async () => { await navigator.clipboard.writeText(issued); notify("Đã sao chép mã mời."); })} disabled={busy}><Copy size={16} /> Sao chép mã</button>
          </div>
          <p className="form-hint">{cloud ? "Gửi mã này cho người bạn muốn mời. Mã có hiệu lực trong 7 ngày." : "Mã tạo trong bản dùng thử chỉ lưu trên trình duyệt này."}</p>
        </div> : <form onSubmit={createInvite}>
          <p>Người nhận chỉ có thể mở sổ sau khi chấp nhận lời mời.</p>
          <label>Quyền truy cập<select name="role"><option value="viewer">Chỉ xem</option><option value="editor">Có thể chỉnh sửa</option></select></label>
          <button className="button primary" disabled={busy}>Tạo mã mời</button>
        </form>)}
        {panel === "join" && (invitation ? <div className="invite-result">
          <div className="invite-preview">
            <span className="mini-cover" aria-hidden="true"><BookOpen size={19} /></span>
            <div><h3>{invitation.title}</h3><p>Lời mời từ <strong>{invitation.owner}</strong></p><p>{roles[invitation.role]}</p></div>
          </div>
          <div className="dialog-actions"><button className="button outline" disabled={busy} onClick={() => void answer(false)}>Từ chối</button>
            <button className="button primary" disabled={busy} onClick={() => void answer(true)}><Check size={17} /> Chấp nhận</button></div>
        </div> : <form onSubmit={join}>
          <label>Mã mời<input name="code" value={code} required maxLength={48} autoCapitalize="characters" autoComplete="off" onChange={(event) => setCode(event.target.value)} /></label>
          {!cloud && <p className="form-hint">Mã thử <button className="text-button" type="button" onClick={() => setCode("MINHAN26")}>MINHAN26</button></p>}
          <button className="button primary" disabled={busy}>Kiểm tra mã</button>
        </form>)}
        {panel === "account" && user && <div className="invite-result">
          <div className="account-card"><UserRound size={22} aria-hidden="true" /><div><small>Email</small><p>{user.email}</p></div></div>
          <button className="button outline" type="button" disabled={signingIn} onClick={() => void googleLogin()}>Cấp quyền Google Drive</button>
          <button className="button outline" disabled={busy} onClick={() => void act(async () => {
            const { error } = await cloud!.auth.signOut();
            if (error) throw error;
            setPanel(null);
          })}>Đăng xuất</button></div>}
        {panel === "album" && entry && albumPhoto && <div className="album">
          <div className="album-image"
            onTouchStart={(event) => { const t = event.touches[0]; swipe.current = event.touches.length === 1 ? { x: t.clientX, y: t.clientY } : null; }}
            onTouchCancel={() => { swipe.current = null; }}
            onTouchEnd={(event) => finishSwipe(event, (step) => setAlbumIndex((i) => Math.max(0, Math.min(entry.photos.length - 1, i + step))))}>
            <div className="album-print" key={albumPhoto.id}><div className="album-print" key={albumPhoto.id}><Picture photo={albumPhoto} alt={"Ảnh " + (albumIndex + 1) + " trong bộ ảnh"} /></div></div>
          </div>
          {entry.photos.length > 1 && <p className="album-swipe-tip">Vuốt ảnh để lật trang</p>}
          <div className="album-nav">
            <button className="icon-button" aria-label="Ảnh trước" disabled={albumIndex === 0} onClick={() => setAlbumIndex((i) => i - 1)}><ArrowLeft size={21} /></button>
            <span aria-live="polite">{albumIndex + 1} / {entry.photos.length}</span>
            <button className="icon-button" aria-label="Ảnh tiếp theo" disabled={albumIndex + 1 >= entry.photos.length} onClick={() => setAlbumIndex((i) => i + 1)}><ArrowRight size={21} /></button>
          </div>
          {entry.photos.length > 1 && <p className="album-swipe-tip">Vuốt ảnh để lật trang</p>}
        </div>}
      </div>}
    </dialog>
  </div>;
}
