import { createClient } from "npm:@supabase/supabase-js@2.120.0";

function env(name: string) {
  const value = Deno.env.get(name);
  if (!value) throw new Error("Missing setting: " + name);
  return value;
}

const localClient = {
  origin: env("APP_ORIGIN"),
  id: env("GOOGLE_CLIENT_ID"),
  secret: env("GOOGLE_CLIENT_SECRET"),
  prefix: "",
};
const publicOrigin = Deno.env.get("APP_PUBLIC_ORIGIN");
const publicClient = publicOrigin ? {
  origin: publicOrigin,
  id: env("GOOGLE_PUBLIC_CLIENT_ID"),
  secret: env("GOOGLE_PUBLIC_CLIENT_SECRET"),
  prefix: "public_",
} : undefined;
const clients = publicClient ? [localClient, publicClient] : [localClient];
type GoogleClient = typeof localClient;
const corsHeaders = {
  "Vary": "Origin",
  "Access-Control-Allow-Headers": "authorization, apikey, content-type, x-client-info",
  "Access-Control-Allow-Methods": "POST, OPTIONS",
  "Cache-Control": "private, no-store",
};
const db = createClient(env("SUPABASE_URL"), env("SUPABASE_SERVICE_ROLE_KEY"), {
  auth: { persistSession: false, autoRefreshToken: false },
});
const binary = (text: string) => Uint8Array.from(atob(text), c => c.charCodeAt(0));
const secret = await crypto.subtle.importKey("raw", binary(env("DRIVE_KEY")), "AES-GCM", false, ["encrypt","decrypt"]);
const encoder = new TextEncoder();
const driveApi = "https://www.googleapis.com/drive/v3/";
const driveId = /^[\w-]{1,255}$/;
const uuid = /^[0-9a-f]{8}(?:-[0-9a-f]{4}){3}-[0-9a-f]{12}$/i;
const extensions: Record<string, string> = {
  "image/jpeg": "jpg", "image/png": "png", "image/gif": "gif",
  "image/webp": "webp", "image/avif": "avif",
};
const maxImageBytes = 25 * 1024 * 1024;

class DriveProblem extends Error {
  constructor(message: string, readonly status = 400) { super(message); }
}

async function driveHeaders(owner: string, account: string) {
  const { data, error } = await db.from("drive_connections").select("credential")
    .eq("user_id", owner).eq("account", account).single();
  if (error || !data) throw new DriveProblem("Chủ sổ cần kết nối lại Google Drive.", 409);
  const bytes = binary(data.credential);
  const plaintext = await crypto.subtle.decrypt({
    name: "AES-GCM", iv: bytes.slice(0, 12), additionalData: encoder.encode(owner + ":" + account),
  }, secret, bytes.slice(12));
  const oauth = account.startsWith("public_") ? publicClient : localClient;
  if (!oauth) throw new Error("Missing OAuth client");
  try {
    const tokens = await googleToken(oauth, { grant_type: "refresh_token", refresh_token: new TextDecoder().decode(plaintext) });
    return { Authorization: "Bearer " + tokens.access_token };
  } catch {
    throw new DriveProblem("Không kết nối được Drive của chủ sổ. Hãy thử lại hoặc nhờ chủ sổ kết nối lại.", 409);
  }
}

async function imageBody(request: Request, type: string) {
  const extension = Object.hasOwn(extensions, type) ? extensions[type] : undefined;
  if (!extension || !request.body) throw new DriveProblem("Định dạng ảnh không được hỗ trợ.");
  const reader = request.body.getReader();
  const parts: Uint8Array<ArrayBuffer>[] = [];
  let size = 0;
  for (;;) {
    const { done, value } = await reader.read();
    if (done) break;
    size += value.byteLength;
    if (size > maxImageBytes) {
      await reader.cancel();
      throw new DriveProblem("Ảnh phải nhỏ hơn hoặc bằng 25 MB.", 413);
    }
    parts.push(new Uint8Array(value));
  }
  if (!size) throw new DriveProblem("Ảnh tải lên bị trống.");
  const blob = new Blob(parts);
  const header = new Uint8Array(await blob.slice(0, 64).arrayBuffer());
  const text = new TextDecoder("latin1").decode(header);
  const matches = {
    "image/jpeg": header[0] === 255 && header[1] === 216 && header[2] === 255,
    "image/png": header[0] === 137 && text.slice(1, 8) === "PNG\r\n\x1a\n",
    "image/gif": text.startsWith("GIF87a") || text.startsWith("GIF89a"),
    "image/webp": text.startsWith("RIFF") && text.slice(8, 12) === "WEBP",
    "image/avif": text.slice(4, 8) === "ftyp" && /avi[fs]/.test(text.slice(8)),
  };
  if (!matches[type as keyof typeof matches]) throw new DriveProblem("Nội dung tệp không khớp định dạng ảnh.");
  return { blob, extension };
}

async function bindFolder(owner: string, bookId: string, account: string, folderId: string) {
  const { data: book } = await db.from("books").select("id").eq("id", bookId).eq("owner_id", owner).maybeSingle();
  if (!book) throw new DriveProblem("Chỉ chủ sổ được đổi thư mục Drive.", 403);
  const headers = await driveHeaders(owner, account);
  const response = await fetch(driveApi + "files/" + folderId + "?fields=name,mimeType,trashed,ownedByMe,capabilities(canAddChildren)", { headers });
  if (!response.ok) throw new DriveProblem("Không mở được thư mục Drive đã chọn.");
  const folder = await response.json();
  if (folder.trashed || !folder.ownedByMe || !folder.capabilities?.canAddChildren ||
      folder.mimeType !== "application/vnd.google-apps.folder") {
    throw new DriveProblem("Hãy chọn thư mục thuộc Drive của bạn và có quyền thêm ảnh.");
  }
  const { error } = await db.from("book_drive_folders").upsert({
    book_id: bookId, owner_id: owner, account, folder_id: folderId, name: folder.name,
  });
  if (error) throw error;
  return { name: folder.name };
}

async function uploadBookPhoto(request: Request, args: URLSearchParams, actor: string, role: unknown) {
  const bookId = args.get("book") ?? "";
  const day = args.get("day") ?? "";
  const id = args.get("id")?.toLowerCase() ?? "";
  if (!uuid.test(bookId) || !uuid.test(id) || !/^\d{4}-\d{2}-\d{2}$/.test(day) ||
      !Number.isFinite(Date.parse(day)) || new Date(day).toISOString().slice(0, 10) !== day) {
    throw new DriveProblem("Thông tin ảnh hoặc ngày không hợp lệ.");
  }
  if (role !== "owner" && role !== "editor") throw new DriveProblem("Bạn không có quyền góp ảnh vào sổ này.", 403);

  const lookup = () => db.from("book_drive_uploads").select("*").eq("id", id).maybeSingle();
  let { data: job, error } = await lookup();
  if (error) throw error;
  function checkJob() {
    if (!job || job.actor !== actor || job.book_id !== bookId || job.day !== day) {
      throw new DriveProblem("Mã tải ảnh không khớp với sổ và ngày đã chọn.", 409);
    }
  }
  if (job) {
    checkJob();
    if (job.photo_id) return { photoId: job.photo_id };
  }
  const type = request.headers.get("content-type") ?? "";
  const { blob, extension } = await imageBody(request, type);
  if (!job) {
    const { data: folder, error: folderError } = await db.from("book_drive_folders").select("*").eq("book_id", bookId).maybeSingle();
    if (folderError) throw folderError;
    if (!folder) throw new DriveProblem("Chủ sổ cần thiết lập thư mục Drive trong Tùy chọn sổ trên web.", 409);
    const headers = await driveHeaders(folder.owner_id, folder.account);
    const result = await fetch(driveApi + "files/generateIds?count=1&space=drive", { headers });
    if (!result.ok) throw new DriveProblem("Drive chưa sẵn sàng nhận ảnh. Hãy thử lại.", 502);
    const fileId = (await result.json()).ids?.[0];
    if (typeof fileId !== "string" || !driveId.test(fileId)) throw new Error("Missing Drive file ID");
    const reserved = await db.from("book_drive_uploads").upsert({
      id, actor, book_id: bookId, day, owner_id: folder.owner_id,
      account: folder.account, folder_id: folder.folder_id, file_id: fileId,
    }, { onConflict: "id", ignoreDuplicates: true });
    if (reserved.error) throw reserved.error;
    ({ data: job, error } = await lookup());
    if (error) throw error;
  }
  checkJob();
  if (!job) throw new Error("Missing upload");
  if (job.photo_id) return { photoId: job.photo_id };
  const headers = await driveHeaders(job.owner_id, job.account);
  const boundary = crypto.randomUUID();
  const body = new Blob([
    "--" + boundary + "\r\nContent-Type: application/json; charset=UTF-8\r\n\r\n",
    JSON.stringify({ id: job.file_id, name: day + "-" + id + "." + extension, parents: [job.folder_id] }),
    "\r\n--" + boundary + "\r\nContent-Type: " + type + "\r\n\r\n", blob,
    "\r\n--" + boundary + "--\r\n",
  ]);
  const uploaded = await fetch("https://www.googleapis.com/upload/drive/v3/files?uploadType=multipart", {
    method: "POST", headers: { ...headers, "Content-Type": "multipart/related; boundary=" + boundary }, body,
  });
  if (uploaded.status === 409) {
    const existing = await fetch(driveApi + "files/" + job.file_id + "?fields=parents,trashed,mimeType", { headers });
    const file = await existing.json();
    if (!existing.ok || file.trashed || !file.parents?.includes(job.folder_id) || file.mimeType !== type) {
      throw new DriveProblem("Ảnh trên Drive không còn khả dụng.", 409);
    }
  } else if (!uploaded.ok) {
    throw new DriveProblem("Drive chưa nhận được ảnh. Hãy thử lại hoặc nhờ chủ sổ kiểm tra thư mục và dung lượng.", 502);
  }
  const recorded = await db.from("book_drive_uploads").update({ uploaded: true }).eq("id", id);
  if (recorded.error) throw recorded.error;
  if (args.get("stage") === "1") return { photoId: id };
  const { data: photoId, error: saveError } = await db.rpc("finish_book_drive_upload", { upload_id: id, contributor: actor });
  if (saveError) throw saveError;
  return { photoId };
}

async function googleToken(client: GoogleClient, params: Record<string, string>) {
  const result = await fetch("https://oauth2.googleapis.com/token", {
    method: "POST", body: new URLSearchParams({
      client_id: client.id, client_secret: client.secret, ...params,
    }),
  });
  if (!result.ok) throw new Error("Drive authorization expired");
  return await result.json();
}

async function connect(userId: string, code: string, client: GoogleClient, cors: HeadersInit) {
  const tokens = await googleToken(client, { grant_type: "authorization_code", code, redirect_uri: client.origin });
  if (tokens.scope !== "https://www.googleapis.com/auth/drive.file") throw new Error("Unexpected scope");
  const result = await fetch("https://www.googleapis.com/drive/v3/about?fields=user(permissionId)", {
    headers: { Authorization: "Bearer " + tokens.access_token },
  });
  const permissionId = (await result.json()).user?.permissionId;
  if (!result.ok || !permissionId || !/^[a-zA-Z0-9_-]+$/.test(permissionId)) throw new Error("Invalid account");
  const account = client.prefix + permissionId;
  if (tokens.refresh_token) {
    const iv = crypto.getRandomValues(new Uint8Array(12));
    const bytes = await crypto.subtle.encrypt({
      name: "AES-GCM", iv, additionalData: encoder.encode(userId + ":" + account),
    }, secret, encoder.encode(tokens.refresh_token));
    const credential = btoa(String.fromCharCode(...iv, ...new Uint8Array(bytes)));
    const { error } = await db.from("drive_connections").upsert({ user_id: userId, account, credential });
    if (error) throw error;
  } else {
    const { error } = await db.from("drive_connections").select("account").eq("user_id", userId).eq("account", account).single();
    if (error) throw error;
  }
  return Response.json({ token: tokens.access_token, account }, { headers: cors });
}

Deno.serve(async request => {
  const args = new URL(request.url).searchParams;
  const upload = args.get("action") === "upload";
  const nativePhoto = args.get("action") === "photo";
  const origin = request.headers.get("origin");
  const client = clients.find(candidate => candidate.origin === origin);
  if (!client && (origin || (!upload && !nativePhoto))) return new Response(null, { status: 403 });
  const cors = client ? { ...corsHeaders, "Access-Control-Allow-Origin": client.origin } : corsHeaders;
  if (request.method === "OPTIONS") return new Response(null, { headers: cors });
  if (request.method !== "POST") return new Response(null, { status: 405, headers: cors });
  try {
    const authorization = request.headers.get("Authorization") ?? "";
    const caller = createClient(env("SUPABASE_URL"), env("SUPABASE_ANON_KEY"), {
      global: { headers: { Authorization: authorization } },
    });
    const { data: { user } } = await caller.auth.getUser(authorization.replace(/^Bearer /i, ""));
    if (!user) return new Response(null, { status: 401, headers: cors });
    if (upload) {
      const bookId = args.get("book") ?? "";
      if (!uuid.test(bookId)) throw new DriveProblem("Cuốn sổ không hợp lệ.");
      const { data: role, error } = await caller.rpc("book_role", { target: bookId });
      if (error) throw error;
      return Response.json(await uploadBookPhoto(request, args, user.id, role), { headers: cors });
    }
    const payload = nativePhoto ? { photoId: args.get("photo") } : await request.json();
    const { code, photoId, bookId, account: folderAccount, folderId } = payload;
    if (typeof code === "string" && code && client) return await connect(user.id, code, client, cors);
    if (uuid.test(bookId ?? "") && driveId.test(folderAccount ?? "") && driveId.test(folderId ?? "")) {
      return Response.json(await bindFolder(user.id, bookId, folderAccount, folderId), { headers: cors });
    }

    // Resolve through the viewer's RLS policies before using any uploader credential.
    if (typeof photoId !== "string" || !uuid.test(photoId)) throw new DriveProblem("Mã ảnh không hợp lệ.");
    const { data: row } = await caller.from("entry_photos").select("path,entry_id").eq("id", photoId).single();
    if (!row) throw new Error("Photo unavailable");
    const [kind, account, id, uploader, page] = row.path.split(":");
    if (kind !== "drive" || page !== row.entry_id || !/^[\w-]+$/.test(id)) throw new Error("Invalid photo");
    const headers = await driveHeaders(uploader, account);
    const url = "https://www.googleapis.com/drive/v3/files/" + id + "?supportsAllDrives=true";
    const wantsThumbnail = nativePhoto && args.get("size") === "thumbnail";
    const fields = wantsThumbnail ? "trashed,mimeType,thumbnailLink" : "trashed,mimeType";
    const info = await (await fetch(url + "&fields=" + fields, { headers })).json();
    if (info.trashed || !/^image\/(jpeg|png|gif|webp|avif)$/.test(info.mimeType)) throw new Error("Not an image");
    if (wantsThumbnail && typeof info.thumbnailLink === "string" && URL.canParse(info.thumbnailLink)) {
      const thumbnailUrl = new URL(info.thumbnailLink);
      const trustedHost = thumbnailUrl.hostname === "drive.google.com" ||
        /^lh\d+\.googleusercontent\.com$/.test(thumbnailUrl.hostname);
      if (thumbnailUrl.protocol === "https:" && trustedHost && !thumbnailUrl.port &&
          !thumbnailUrl.username && !thumbnailUrl.password) {
        try {
          const thumbnail = await fetch(thumbnailUrl, { headers, redirect: "error", signal: AbortSignal.timeout(5000) });
          const type = thumbnail.headers.get("Content-Type")?.split(";")[0];
          if (thumbnail.ok && type && Object.hasOwn(extensions, type)) {
            return new Response(thumbnail.body, { headers: {
              ...cors, "Content-Type": type, "X-Content-Type-Options": "nosniff", "X-Image-Variant": "thumbnail",
            } });
          }
          await thumbnail.body?.cancel();
        } catch {
          // Drive may expire or redirect its thumbnail; serve the authorized original below.
        }
      }
    }
    const image = await fetch(url + "&alt=media", { headers });
    if (!image.ok) throw new Error("Unavailable");
    return new Response(image.body, { headers: { ...cors, "Content-Type": info.mimeType, "X-Content-Type-Options": "nosniff" } });
  } catch (error) {
    if (error instanceof DriveProblem) {
      return Response.json({ error: error.message }, { status: error.status, headers: cors });
    }
    return Response.json({ error: "Không truy cập được ảnh hoặc tài khoản Drive." }, { status: 403, headers: cors });
  }
});
