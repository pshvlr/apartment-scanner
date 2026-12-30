// Ставить сховище у ваш акаунт Cloudflare: npm ci && node setup.mjs
// Перед цим один раз: npx wrangler login
// Ключі ніколи не друкуються: вони йдуть у Cloudflare і в сторінку keys.html, яка лишається на цьому комп'ютері.
// Повторний запуск створює нові ключі, старі перестають діяти. Файли у сховищі лишаються.
import { spawnSync } from "node:child_process";
import { randomBytes } from "node:crypto";
import { rmSync, writeFileSync } from "node:fs";
import QR from "qrcode";

process.chdir(import.meta.dirname);
function wrangler(args, input) {
  const run = spawnSync(process.execPath, ["node_modules/wrangler/bin/wrangler.js", ...args], { input, encoding: "utf8" });
  if (run.status !== 0) {
    console.error(run.stdout + run.stderr);
    process.exit(1);
  }
  return run.stdout;
}

const url = wrangler(["deploy"]).match(/https:\/\/[\w.-]+\.workers\.dev/)?.[0];
if (!url) { console.error("Cloudflare не повернув адресу сховища"); process.exit(1); }
const phone = randomBytes(32).toString("base64url"), editor = randomBytes(32).toString("base64url");
wrangler(["secret", "bulk"], JSON.stringify({ PHONE_KEY: phone, EDITOR_KEY: editor }));

const link = `flatscanner://cloud?url=${encodeURIComponent(url)}&key=${phone}`;
rmSync("keys.html", { force: true });
writeFileSync("keys.html", `<!doctype html><html lang="uk"><meta charset="utf-8"><title>Ключі сховища</title>
<style>body{font:18px/1.5 system-ui;max-width:640px;margin:40px auto;padding:0 20px;color:#1b2333}code{word-break:break-all;background:#e3ebf8;padding:2px 6px;border-radius:6px}</style>
<h1>Ключі сховища</h1>
<h2>1. Телефон</h2><p>Наведіть камеру iPhone на код і відкрийте «Сканер квартири».</p>${await QR.toString(link, { type: "svg", width: 320, margin: 2 })}
<h2>2. Claude</h2><p>Адреса: <code>${new URL(url).host}</code></p><p>Ключ: <code>${editor}</code></p>
<p>Нікому не надсилайте цю сторінку. Коли все під'єднано, видаліть файл keys.html.</p></html>`, { mode: 0o600 });
console.log("Готово. Адреса:", url, "\nВідкрийте keys.html на цьому комп'ютері.");
