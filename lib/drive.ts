import { cloud } from "./cloud";
import type { Session as AuthSession } from "@supabase/supabase-js";

const client = process.env.NEXT_PUBLIC_GOOGLE_CLIENT_ID;
const scope = "https://www.googleapis.com/auth/drive.file";
const api = "https://www.googleapis.com/drive/v3/";
export const imageTypes = "image/jpeg,image/png,image/webp,image/avif,image/gif";
type Session = { token: string; account: string; until: number };
let session: Session | undefined;
let loading: Promise<void> | undefined;

export function disconnect() {
  session = undefined;
}
export function connected() {
  return Boolean(session && session.until > Date.now());
}

function loadScript(src: string) {
  return new Promise<void>((resolve, reject) => {
    const script = document.createElement("script");
    script.src = src;
    script.onload = () => resolve();
    script.onerror = () => reject(new Error("Không tải được dịch vụ Google. Kiểm tra kết nối mạng."));
    document.head.appendChild(script);
  });
}

export function prepareGoogle() {
  if (!loading) {
    loading = loadScript("https://accounts.google.com/gsi/client").catch(error => {
      loading = undefined;
      throw error;
    });
  }
  return loading;
}

export async function connect() {
  if (!client) throw new Error("Thiếu cấu hình Google Drive.");
  await prepareGoogle();
  const token = await new Promise<string>((resolve, reject) => {
    google.accounts.oauth2.initTokenClient({
      client_id: client, scope, include_granted_scopes: false,
      error_callback: () => reject(new Error("Cửa sổ đăng nhập đã đóng hoặc bị chặn.")),
      callback: response => response.access_token
        ? resolve(response.access_token)
        : reject(new Error("Google chưa cấp quyền Drive.")),
    }).requestAccessToken();
  });
  const response = await fetch(api + "about?fields=user(permissionId)", { headers: { Authorization: "Bearer " + token } });
  if (!response.ok) throw new Error("Không xác định được tài khoản Drive.");
  const account = (await response.json()).user?.permissionId;
  if (!account) throw new Error("Tài khoản Google chưa có Drive.");
  session = { token, account, until: Date.now() + 3300000 };
}

function authorize(account?: string) {
  if (!session || !connected()) throw new Error("Hãy kết nối lại Google Drive.");
  if (account && account !== session.account) throw new Error("Hãy chọn đúng tài khoản Drive đã liên kết với thư mục.");
  return session;
}

async function request(url: string, account: string, options: RequestInit = {}) {
  const headers = new Headers(options.headers);
  headers.set("Authorization", "Bearer " + authorize(account).token);
  const response = await fetch(url, { ...options, headers });
  if (response.status === 401) disconnect();
  if (!response.ok && response.status !== 409) {
    throw new Error(response.status === 401 ? "Phiên Drive đã hết hạn. Hãy kết nối lại." :
      "Không truy cập được tệp hoặc thư mục. Kiểm tra quyền Drive và dung lượng còn trống.");
  }
  return response;
}

async function bookDriveRequest(body: BodyInit, type: string, query = "", activeSession?: AuthSession, signal?: AbortSignal) {
  const session = activeSession ?? (await cloud?.auth.getSession())?.data.session;
  if (!session) throw new Error("Hãy đăng nhập lại.");
  const response = await fetch(process.env.NEXT_PUBLIC_SUPABASE_URL + "/functions/v1/drive" + query, {
    method: "POST",
    headers: {
      Authorization: "Bearer " + session.access_token,
      apikey: process.env.NEXT_PUBLIC_SUPABASE_PUBLISHABLE_KEY!,
      "Content-Type": type,
    },
    body,
    signal: signal ?? (type === "application/json" ? AbortSignal.timeout(45_000) : undefined),
  });
  const result = await response.json().catch(() => null);
  if (!response.ok) throw new Error(result?.error ?? "Chưa gửi được ảnh. Hãy thử lại.");
  return result;
}

export async function registerGoogleDrive(session: AuthSession) {
  if (!session.provider_refresh_token) return;
  await bookDriveRequest(JSON.stringify({ refreshToken: session.provider_refresh_token }), "application/json", "?action=login-drive", session);
}

export type DriveStatus = "linked" | "unlinked" | "reauthorize";

export async function getDriveStatus(): Promise<DriveStatus> {
  const { status } = await bookDriveRequest("{}", "application/json", "?action=drive-status");
  if (status === "linked" || status === "unlinked" || status === "reauthorize") return status;
  throw new Error("Chưa kiểm tra được quyền Drive.");
}

export async function ensureBookDriveFolder(bookId: string): Promise<string> {
  const result = await bookDriveRequest(JSON.stringify({ bookId }), "application/json", "?action=book-folder");
  return result.name;
}

export async function bookDriveFolder(bookId: string) {
  if (!cloud) return null;
  const { data, error } = await cloud.from("book_drive_folders").select("name").eq("book_id", bookId).maybeSingle();
  if (error) throw error;
  return (data?.name as string | undefined) ?? null;
}

export async function uploadBookPhoto(bookId: string, day: string, id: string, file: File, mode: "stage" | "save" = "stage"): Promise<string> {
  const query = new URLSearchParams({ action: "upload", book: bookId, day, id });
  if (mode === "stage") query.set("stage", "1");
  const result = await bookDriveRequest(file, file.type, "?" + query, undefined,
    mode === "save" ? AbortSignal.timeout(120_000) : undefined);
  if (typeof result?.photoId !== "string") throw new Error("Chưa xác nhận được ảnh đã lưu. Hãy thử lại.");
  return result.photoId;
}

export async function driveImage(photoId: string, path: string, thumbnail = false, signal?: AbortSignal) {
  let blob: Blob;
  if (cloud) {
    const { data } = await cloud.auth.getSession();
    if (!data.session) throw new Error("Hãy đăng nhập lại.");
    const query = thumbnail ? "?" + new URLSearchParams({ action: "photo", photo: photoId, size: "thumbnail" }) : "";
    const response = await fetch(process.env.NEXT_PUBLIC_SUPABASE_URL + "/functions/v1/drive" + query, {
      method: "POST",
      headers: {
        Authorization: "Bearer " + data.session.access_token,
        apikey: process.env.NEXT_PUBLIC_SUPABASE_PUBLISHABLE_KEY!,
        "Content-Type": "application/json",
      },
      body: JSON.stringify({ photoId }),
      signal,
    });
    if (!response.ok) throw new Error("Ảnh Drive không khả dụng.");
    blob = await response.blob();
  } else {
    const [, account, id] = path.split(":");
    blob = await (await request(api + "files/" + encodeURIComponent(id) + "?alt=media&supportsAllDrives=true", account)).blob();
  }
  if (!imageTypes.split(",").includes(blob.type)) throw new Error("Định dạng ảnh không được hỗ trợ.");
  return URL.createObjectURL(blob);
}

