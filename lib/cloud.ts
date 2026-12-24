import { createClient, type User } from "@supabase/supabase-js";
import { entryDecoration, isBookCoverColor, isEntryTheme, type Book, type BookCoverColor, type BookMember, type Entry, type EntryDecoration, type Invitation, type Photo, type Role } from "./model";

const url = process.env.NEXT_PUBLIC_SUPABASE_URL;
const key = process.env.NEXT_PUBLIC_SUPABASE_PUBLISHABLE_KEY;
export const hasCloud = Boolean(url && key);
const localOnly = typeof window !== "undefined" && new URLSearchParams(window.location.search).get("local") === "1";
export const cloud = url && key && !localOnly ? createClient(url, key) : null;
const database = () => {
  if (!cloud) throw new Error("Chưa cấu hình Supabase.");
  return cloud;
};

export async function signInWithGoogle(withDrive = true, accountEmail?: string) {
  if (!url || !key) throw new Error("Chưa cấu hình đăng nhập Google.");
  const client = cloud ?? createClient(url, key, {
    auth: { persistSession: false, autoRefreshToken: false, detectSessionInUrl: false },
  });
  const { error } = await client.auth.signInWithOAuth({
    provider: "google",
    options: {
      redirectTo: location.origin,
      scopes: withDrive ? "https://www.googleapis.com/auth/drive.file" : undefined,
      queryParams: withDrive
        ? { access_type: "offline", prompt: "consent select_account", ...(accountEmail ? { login_hint: accountEmail } : {}) }
        : { prompt: "select_account" },
    },
  });
  if (error) throw error;
}

export async function cloudBooks(user: User): Promise<Book[]> {
  const db = database();
  const [books, members] = await Promise.all([
    db.from("books").select("id,title,description,owner_id,owner_name,cover_color,cover_path").order("created_at"),
    db.from("book_members").select("book_id,role"),
  ]);
  if (books.error) throw books.error;
  if (members.error) throw members.error;
  const roles = new Map(members.data.map((member) => [member.book_id, member.role as Role]));
  return books.data.map((book) => ({
    id: book.id, title: book.title, description: book.description, owner: book.owner_name,
    role: book.owner_id === user.id ? "owner" : roles.get(book.id) ?? "viewer", entries: [],
    coverColor: isBookCoverColor(book.cover_color) ? book.cover_color : null,
    coverPath: book.cover_path,
  }));
}

function orderedPhotos(items: { id: string; path: string; sort_order: number | null; added_at: string }[]): Photo[] {
  return items.sort((a, b) =>
    (a.sort_order ?? Infinity) - (b.sort_order ?? Infinity) ||
    a.added_at.localeCompare(b.added_at) || a.id.localeCompare(b.id))
    .map(photo => ({ id: photo.id, url: photo.path }));
}

export async function cloudEntries(bookId: string): Promise<Entry[]> {
  const { data, error } = await database().from("entries")
    .select("id,day,note,theme,decoration,entry_photos(id,path,added_at,sort_order)").eq("book_id", bookId).order("day");
  if (error) throw error;
  return data.map((entry) => ({
    id: entry.id, day: entry.day, note: entry.note,
    theme: isEntryTheme(entry.theme) ? entry.theme : null,
    decoration: entryDecoration(isEntryTheme(entry.theme) ? entry.theme : null, entry.decoration),
    photos: orderedPhotos(entry.entry_photos),
  }));
}

export async function signedPhoto(path: string) {
  const { data, error } = await database().storage.from("journal-photos").createSignedUrl(path, 300);
  if (error) throw error;
  return data.signedUrl;
}

export async function cloudPhotoDays(bookId: string, from: number, size: number, signal: AbortSignal) {
  const { data, error } = await database().from("entries")
    .select("id,day,entry_photos!inner(id,path,added_at,sort_order)")
    .eq("book_id", bookId).order("day", { ascending: false }).order("id")
    .range(from, from + size - 1).abortSignal(signal);
  if (error) throw error;
  return data.map(entry => ({ id: entry.id as string, day: entry.day as string, photos: orderedPhotos(entry.entry_photos) }));
}

export async function createCloudBook(title: string, description: string) {
  const { data, error } = await database().from("books").insert({ title, description }).select("id").single();
  if (error) throw error;
  return data.id as string;
}

export async function deleteCloudBook(bookId: string) {
  const { data, error } = await database().from("books").delete().eq("id", bookId).select("id,cover_path").maybeSingle();
  if (error) throw error;
  if (!data) throw new Error("Cuốn sổ không còn tồn tại hoặc bạn không có quyền xóa.");
  if (data.cover_path) await clearCoverThumb(data.cover_path);
}

function coverBucket() { return database().storage.from("book-covers"); }

export async function loadCoverThumb(path: string) {
  const { data, error } = await coverBucket().download(path);
  if (error) throw error;
  return data;
}

async function clearCoverThumb(path: string) {
  // A failed cleanup must not undo an already saved cover or book deletion.
  await coverBucket().remove([path]).catch(() => {});
}

export async function updateCloudBookCover(book: Book, color: BookCoverColor, useImage: boolean, thumbnail?: string) {
  let staged: string | undefined;
  if (useImage && thumbnail) {
    staged = book.id + "/" + crypto.randomUUID() + ".jpg";
    const file = await (await fetch(thumbnail)).blob();
    const { error } = await coverBucket().upload(staged, file, { contentType: "image/jpeg" });
    if (error) throw error;
  }
  const oldPath = book.coverPath ?? null;
  const path = useImage ? staged ?? oldPath : null;
  const query = database().from("books").update({ cover_color: color, cover_path: path }).eq("id", book.id);
  try {
    const { data, error } = await (oldPath ? query.eq("cover_path", oldPath) : query.is("cover_path", null)).select("id").maybeSingle();
    if (error) throw error;
    if (!data) throw new Error("Bìa sổ đã thay đổi. Hãy mở lại sổ rồi thử lại.");
  } catch (error) {
    if (staged) await clearCoverThumb(staged);
    throw error;
  }
  if (oldPath && oldPath !== path) await clearCoverThumb(oldPath);
  return { coverColor: color, coverPath: path };
}

export async function updateCloudBook(bookId: string, title: string, description: string) {
  const { data, error } = await database().from("books").update({ title, description }).eq("id", bookId)
    .select("id,title,description").maybeSingle();
  if (error) throw error;
  if (!data) throw new Error("Cuốn sổ không còn tồn tại hoặc bạn không có quyền sửa.");
  return { title: data.title as string, description: data.description as string };
}

export async function deleteCloudEntry(bookId: string, entryId: string) {
  const { data, error } = await database().from("entries").delete().eq("book_id", bookId).eq("id", entryId).select("id").maybeSingle();
  if (error) throw error;
  if (!data) throw new Error("Ngày này không còn tồn tại hoặc bạn không có quyền xóa.");
}

export async function saveCloudEntry(bookId: string, day: string, note: string | null,
  account: string | null, ids: string[], removed: string[], decoration?: EntryDecoration) {
  const db = database();
  const values = { target: bookId, page_day: day, page_note: note };
  const { error } = decoration
    ? await db.rpc("save_decorated_entry", {
      ...values, drive_account: account, file_ids: ids, removed_ids: removed,
      page_theme: decoration.theme, page_decoration: decoration,
    })
    : ids.length
    ? await db.rpc("save_drive_entry", { ...values, drive_account: account, file_ids: ids, removed_ids: removed })
    : removed.length
      ? await db.rpc("edit_entry", { ...values, photo_paths: [], removed_ids: removed })
      : await db.rpc("save_entry", { ...values, photo_paths: [] });
  if (error) throw error;
}

export async function saveCloudBookDriveEntry(bookId: string, day: string, note: string | null,
  uploads: string[], removed: string[], ordered: string[], decoration?: EntryDecoration) {
  const { error } = await database().rpc("save_ordered_book_drive_entry", {
    target: bookId, page_day: day, page_note: note, upload_ids: uploads, removed_ids: removed,
    page_theme: decoration?.theme ?? null, page_decoration: decoration ?? null, ordered_ids: ordered,
  });
  if (error) throw error;
}

export async function saveCloudStickers(bookId: string, entryId: string, decoration: EntryDecoration) {
  const { error } = await database().rpc("save_entry_stickers", {
    target: bookId, page: entryId, page_theme: decoration.theme,
    positions: decoration.stickers, adjustments: decoration.transforms,
  });
  if (error) throw error;
}

export async function makeCloudInvite(bookId: string, role: "viewer" | "editor") {
  const { data, error } = await database().rpc("issue_invite", { target: bookId, access_role: role });
  if (error) throw error;
  return data as string;
}

export async function cloudBookMembers(bookId: string): Promise<BookMember[]> {
  const { data, error } = await database().rpc("list_book_members", { target: bookId });
  if (error) throw error;
  if (!Array.isArray(data)) throw new Error("Không tải được danh sách thành viên.");
  return data.map((row: { member_id: string; display_name: string; role: BookMember["role"] }) =>
    ({ id: row.member_id, name: row.display_name, role: row.role }));
}

export async function manageCloudBookMember(bookId: string, memberId: string, role: BookMember["role"] | null) {
  const { error } = await database().rpc("manage_book_member", { target: bookId, member: memberId, access_role: role });
  if (error) throw error;
}

export async function leaveCloudBook(bookId: string) {
  const { error } = await database().rpc("leave_book", { target: bookId });
  if (error) throw error;
}

export async function peekCloudInvite(code: string): Promise<Invitation | undefined> {
  const { data, error } = await database().rpc("preview_invite", { invite_code: code }).maybeSingle<{
    book_id: string; title: string; owner_name: string; role: "viewer" | "editor";
  }>();
  if (error) throw error;
  if (data) return { bookId: data.book_id, title: data.title, owner: data.owner_name, role: data.role };
}

export async function answerCloudInvite(code: string, accept: boolean) {
  const { error } = await database().rpc("respond_to_invite", { invite_code: code, accept_invite: accept });
  if (error) throw error;
}

