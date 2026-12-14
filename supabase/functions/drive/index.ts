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
  const client = clients.find(candidate => candidate.origin === request.headers.get("origin"));
  if (!client) return new Response(null, { status: 403 });
  const cors = { ...corsHeaders, "Access-Control-Allow-Origin": client.origin };
  if (request.method === "OPTIONS") return new Response(null, { headers: cors });
  if (request.method !== "POST") return new Response(null, { status: 405, headers: cors });
  try {
    const authorization = request.headers.get("Authorization") ?? "";
    const caller = createClient(env("SUPABASE_URL"), env("SUPABASE_ANON_KEY"), {
      global: { headers: { Authorization: authorization } },
    });
    const { data: { user } } = await caller.auth.getUser(authorization.replace(/^Bearer /i, ""));
    if (!user) return new Response(null, { status: 401, headers: cors });
    const { code, photoId } = await request.json();
    if (typeof code === "string" && code) return await connect(user.id, code, client, cors);

    // Resolve through the viewer's RLS policies before using any uploader credential.
    const { data: row } = await caller.from("entry_photos").select("path,entry_id").eq("id", photoId).single();
    if (!row) throw new Error("Photo unavailable");
    const [kind, account, id, uploader, page] = row.path.split(":");
    if (kind !== "drive" || page !== row.entry_id || !/^[\w-]+$/.test(id)) throw new Error("Invalid photo");
    const { data } = await db.from("drive_connections").select("credential")
      .eq("user_id", uploader).eq("account", account).single();
    if (!data) throw new Error("Missing grant");
    const bytes = binary(data.credential);
    const plaintext = await crypto.subtle.decrypt({
      name: "AES-GCM", iv: bytes.slice(0,12), additionalData: encoder.encode(uploader + ":" + account),
    }, secret, bytes.slice(12));
    const uploaderClient = account.startsWith("public_") ? publicClient : localClient;
    if (!uploaderClient) throw new Error("Missing OAuth client");
    const tokens = await googleToken(uploaderClient, { grant_type: "refresh_token", refresh_token: new TextDecoder().decode(plaintext) });
    const headers = { Authorization: "Bearer " + tokens.access_token };
    const url = "https://www.googleapis.com/drive/v3/files/" + id + "?supportsAllDrives=true";
    const info = await (await fetch(url + "&fields=trashed,mimeType", { headers })).json();
    if (info.trashed || !/^image\/(jpeg|png|gif|webp|avif)$/.test(info.mimeType)) throw new Error("Not an image");
    const image = await fetch(url + "&alt=media", { headers });
    if (!image.ok) throw new Error("Unavailable");
    return new Response(image.body, { headers: { ...cors, "Content-Type": info.mimeType, "X-Content-Type-Options": "nosniff" } });
  } catch {
    return Response.json({ error: "Không truy cập được ảnh hoặc tài khoản Drive." }, { status: 403, headers: cors });
  }
});
