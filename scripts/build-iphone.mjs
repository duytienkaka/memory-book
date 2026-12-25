import { spawnSync } from "node:child_process";
import { cpSync, existsSync, mkdirSync, writeFileSync } from "node:fs";
import { loadEnvFile } from "node:process";
import { fileURLToPath } from "node:url";

const root = fileURLToPath(new URL("../", import.meta.url));
process.chdir(root);
if (existsSync(".env.local")) loadEnvFile(".env.local");

const settings = {
  SUPABASE_URL: process.env.NEXT_PUBLIC_SUPABASE_URL,
  SUPABASE_PUBLISHABLE_KEY: process.env.NEXT_PUBLIC_SUPABASE_PUBLISHABLE_KEY,
};
if (!settings.SUPABASE_URL || !settings.SUPABASE_PUBLISHABLE_KEY) {
  throw new Error("Missing NEXT_PUBLIC_SUPABASE_URL or NEXT_PUBLIC_SUPABASE_PUBLISHABLE_KEY.");
}
if (!existsSync("out/iphone.html")) throw new Error("Build Next.js before adding the iPhone app.");

mkdirSync("mobile/build", { recursive: true });
writeFileSync("mobile/build/iphone-config.json", JSON.stringify(settings));
const build = spawnSync("flutter", [
  "build", "web", "--release", "--base-href", "/iphone-app/",
  "--no-wasm-dry-run", "--no-web-resources-cdn", "--pwa-strategy", "none",
  "--dart-define-from-file", "build/iphone-config.json",
], {
  cwd: "mobile",
  shell: process.platform === "win32",
  stdio: "inherit",
});
if (build.error || build.status !== 0) {
  throw build.error ?? new Error(`Flutter web build exited with code ${build.status}.`);
}
cpSync("mobile/build/web", "out/iphone-app", { recursive: true });
