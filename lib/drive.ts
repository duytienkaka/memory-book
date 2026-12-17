import { cloud } from "./cloud";
import type { Session as AuthSession } from "@supabase/supabase-js";

const client = process.env.NEXT_PUBLIC_GOOGLE_CLIENT_ID;
const key = process.env.NEXT_PUBLIC_GOOGLE_PICKER_KEY;
const project = client?.split("-")[0];
const scope = "https://www.googleapis.com/auth/drive.file";
const api = "https://www.googleapis.com/drive/v3/";
export const driveConfigured = Boolean(client && project && key);
export const imageTypes = "image/jpeg,image/png,image/webp,image/avif,image/gif";
export type DriveItem = { id: string; name: string };
export type Folder = DriveItem & { account: string; writable: boolean };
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
    loading = Promise.all([
      loadScript("https://accounts.google.com/gsi/client"),
      loadScript("https://apis.google.com/js/api.js"),
    ]).then(() => new Promise<void>((resolve, reject) => {
      const { gapi } = window as unknown as { gapi: { load: (name: string, options: object) => void } };
      const fail = () => reject(new Error("Không mở được Google Picker."));
      gapi.load("picker", { callback: resolve, onerror: fail, timeout: 15000, ontimeout: fail });
    })).catch(error => { loading = undefined; throw error; });
  }
  return loading;
}

export async function connect() {
  if (!client || !key) throw new Error("Thiếu cấu hình Google Drive.");
  await prepareGoogle();
  let linkedAccount: string | undefined;
  const token = await new Promise<string>((resolve, reject) => {
    const options = {
      client_id: client, scope, include_granted_scopes: false,
      error_callback: () => reject(new Error("Cửa sổ đăng nhập đã đóng hoặc bị chặn.")),
    };
    const db = cloud;
    if (db) {
      google.accounts.oauth2.initCodeClient({ ...options, ux_mode: "popup", select_account: true,
        callback: async ({ code }) => {
          if (!code) return reject(new Error("Google chưa cấp quyền Drive."));
          try {
            const { data, error } = await db.functions.invoke("drive", { body: { code } });
            if (error || !data?.token) throw new Error("Không liên kết được Drive. Kiểm tra cấu hình máy chủ và quyền Google.");
            linkedAccount = data.account;
            resolve(data.token);
          } catch (error) { reject(error); }
        },
      }).requestCode();
    } else {
      google.accounts.oauth2.initTokenClient({ ...options,
        callback: (response) => response.access_token ? resolve(response.access_token) : reject(new Error("Google chưa cấp quyền Drive.")),
      }).requestAccessToken();
    }
  });
  const response = await fetch(api + "about?fields=user(permissionId)", { headers: { Authorization: "Bearer " + token } });
  if (!response.ok) throw new Error("Không xác định được tài khoản Drive.");
  const account = linkedAccount ?? (await response.json()).user?.permissionId;
  if (!account) throw new Error("Tài khoản Google chưa có Drive.");
  session = { token, account, until: Date.now() + 3300000 };
  return account as string;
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

function pick(dialog: HTMLDialogElement, parent?: Folder, multiple = true) {
  const { token } = authorize(parent?.account);
  return new Promise<DriveItem[]>((resolve, reject) => {
    const view = new google.picker.DocsView(google.picker.ViewId.DOCS);
    if (parent) {
      view.setParent(parent.id);
      view.setMimeTypes(imageTypes);
    } else {
      view.setIncludeFolders(true);
      view.setSelectFolderEnabled(true);
      view.setMimeTypes("application/vnd.google-apps.folder");
    }
    const builder = new google.picker.PickerBuilder().addView(view)
      .setDeveloperKey(key!).setAppId(project!).setOAuthToken(token).setLocale("vi")
      .setTitle(parent ? "Chọn ảnh trong " + parent.name : "Chọn thư mục Google Drive");
    if (parent && multiple) builder.enableFeature(google.picker.Feature.MULTISELECT_ENABLED);
    const picker = builder.setCallback(result => {
      if (String(result.action) === "loaded") return;
      picker.dispose();
      if (dialog.isConnected && !dialog.open) dialog.showModal();
      if (result.action === google.picker.Action.CANCEL) return resolve([]);
      if (result.action !== google.picker.Action.PICKED) return reject(new Error("Google Picker không mở được thư mục."));
      resolve((result.docs ?? []).map(({ id, name }) => ({ id, name: name ?? id })));
    }).build();
    // Picker mounts its iframe outside the native modal's top layer.
    dialog.close();
    try { picker.setVisible(true); }
    catch (error) { dialog.showModal(); reject(error); }
  });
}

const details = async (id: string, account: string) => {
  const fields = "id,name,mimeType,parents,trashed,capabilities(canAddChildren)";
  const res = await request(api + "files/" + encodeURIComponent(id) + "?fields=" + fields + "&supportsAllDrives=true", account);
  return res.json();
};

export async function chooseFolder(dialog: HTMLDialogElement): Promise<Folder | undefined> {
  const { account } = authorize();
  const [item] = await pick(dialog);
  if (!item) return;
  const info = await details(item.id, account);
  if (info.trashed || info.mimeType !== "application/vnd.google-apps.folder") throw new Error("Hãy chọn một thư mục Drive.");
  return { ...item, account, writable: Boolean(info.capabilities?.canAddChildren) };
}

export async function createFolder(name: string): Promise<Folder> {
  const { account } = authorize();
  const title = name.trim();
  if (!title) throw new Error("Hãy nhập tên thư mục.");
  const response = await request(api + "files?fields=id,name,capabilities(canAddChildren)", account, {
    method: "POST",
    headers: { "Content-Type": "application/json" },
    body: JSON.stringify({ name: title, mimeType: "application/vnd.google-apps.folder", parents: ["root"] }),
  });
  if (!response.ok) throw new Error("Không tạo được thư mục trên Drive.");
  const folder = await response.json();
  return { id: folder.id, name: folder.name, account, writable: Boolean(folder.capabilities?.canAddChildren) };
}

export async function chooseImages(dialog: HTMLDialogElement, folder: Folder, multiple = true) {
  const items = await pick(dialog, folder, multiple);
  if (items.length > 12) throw new Error("Mỗi lần chọn tối đa 12 ảnh.");
  for (const item of items) {
    const info = await details(item.id, folder.account);
    if (info.trashed || !info.parents?.includes(folder.id) || !imageTypes.split(",").includes(info.mimeType)) {
      throw new Error("Chỉ chọn ảnh trực tiếp trong thư mục đã liên kết.");
    }
  }
  return items;
}

export async function downloadDriveImage(id: string, account: string) {
  return (await request(api + "files/" + encodeURIComponent(id) + "?alt=media&supportsAllDrives=true", account)).blob();
}

async function bookDriveRequest(body: BodyInit, type: string, query = "", activeSession?: AuthSession) {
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
    signal: type === "application/json" ? AbortSignal.timeout(45_000) : undefined,
  });
  const result = await response.json().catch(() => null);
  if (!response.ok) throw new Error(result?.error ?? "Chưa gửi được ảnh. Hãy thử lại.");
  return result;
}

export async function registerGoogleDrive(session: AuthSession) {
  if (!session.provider_refresh_token) return;
  await bookDriveRequest(JSON.stringify({ refreshToken: session.provider_refresh_token }), "application/json", "?action=login-drive", session);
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

export async function bindBookDriveFolder(bookId: string, folder: Folder): Promise<string> {
  const result = await bookDriveRequest(JSON.stringify({ bookId, account: folder.account, folderId: folder.id }), "application/json");
  return result.name;
}

export async function uploadBookPhoto(bookId: string, day: string, id: string, file: File): Promise<string> {
  const query = new URLSearchParams({ action: "upload", stage: "1", book: bookId, day, id });
  const result = await bookDriveRequest(file, file.type, "?" + query);
  return result.photoId;
}

type Upload = { id: string; folder: string; done: boolean };
const uploads = new WeakMap<File, Upload>();
export async function upload(file: File, folder: Folder) {
  if (!folder.writable) throw new Error("Thư mục chỉ cho phép đọc. Hãy chọn thư mục có quyền tải lên.");
  if (!imageTypes.split(",").includes(file.type) || file.size > 25 * 1024 * 1024 || !file.size) {
    throw new Error("Chọn ảnh JPG, PNG, WebP, AVIF hoặc GIF tối đa 25 MB.");
  }
  let job = uploads.get(file);
  if (!job || job.folder !== folder.id) {
    const result = await request(api + "files/generateIds?count=1&space=drive", folder.account);
    job = { id: (await result.json()).ids[0], folder: folder.id, done: false };
    uploads.set(file, job);
  }
  if (job.done) return job.id;
  const metadata = { id: job.id, name: file.name, parents: [folder.id] };
  const boundary = crypto.randomUUID();
  const body = new Blob([
    "--" + boundary + "\r\nContent-Type: application/json; charset=UTF-8\r\n\r\n",
    JSON.stringify(metadata), "\r\n--" + boundary + "\r\nContent-Type: " + file.type + "\r\n\r\n",
    file, "\r\n--" + boundary + "--\r\n",
  ]);
  const response = await request("https://www.googleapis.com/upload/drive/v3/files?uploadType=multipart&supportsAllDrives=true",
    folder.account, { method: "POST", headers: { "Content-Type": "multipart/related; boundary=" + boundary }, body });
  if (response.status === 409) {
    const info = await details(job.id, folder.account);
    if (info.trashed || !info.parents?.includes(folder.id)) throw new Error("Hãy chọn lại ảnh tải lên.");
  }
  job.done = true;
  return job.id;
}

export async function driveImage(photoId: string, path: string) {
  let blob: Blob;
  if (cloud) {
    const { data } = await cloud.auth.getSession();
    if (!data.session) throw new Error("Hãy đăng nhập lại.");
    const response = await fetch(process.env.NEXT_PUBLIC_SUPABASE_URL + "/functions/v1/drive", {
      method: "POST",
      headers: {
        Authorization: "Bearer " + data.session.access_token,
        apikey: process.env.NEXT_PUBLIC_SUPABASE_PUBLISHABLE_KEY!,
        "Content-Type": "application/json",
      },
      body: JSON.stringify({ photoId }),
    });
    if (!response.ok) throw new Error("Ảnh Drive không khả dụng.");
    blob = await response.blob();
  } else {
    const [, account, id] = path.split(":");
    blob = await downloadDriveImage(id, account);
  }
  if (!imageTypes.split(",").includes(blob.type)) throw new Error("Định dạng ảnh không được hỗ trợ.");
  return URL.createObjectURL(blob);
}

