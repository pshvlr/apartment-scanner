import { DurableObject } from "cloudflare:workers";

/// Приватне сховище квартири. Два ключі:
///   PHONE_KEY   телефон: читає й пише все, може стерти сховище
///   EDITOR_KEY  помічник: читає все, пише лише settings.json та rooms/<id>/edits.json
const FILE = /^(flat\.json|settings\.json|rooms\/[\w-]{1,64}\/(room\.json|edits\.json|mesh\.bin|photos\/[\w-]{1,64}\.jpg))$/;
const EDITABLE = /^(settings\.json|rooms\/[\w-]+\/edits\.json)$/;
const LIMIT = 40 * 1024 * 1024;
const PART = 1024 * 1024;

const say = (status, text) => new Response(text + "\n", { status, headers: { "cache-control": "no-store" } });

async function same(a, b) {
  if (!a || !b || b.length < 32) return false;
  const [x, y] = await Promise.all([a, b].map((s) => crypto.subtle.digest("SHA-256", new TextEncoder().encode(s))));
  return crypto.subtle.timingSafeEqual(x, y);
}

export default {
  async fetch(request, env) {
    const key = request.headers.get("authorization")?.match(/^Bearer (\S+)$/)?.[1];
    const phone = await same(key, env.PHONE_KEY);
    if (!phone && !(await same(key, env.EDITOR_KEY))) return say(401, "Потрібен ключ");

    const { pathname } = new URL(request.url);
    const flat = env.FLAT.get(env.FLAT.idFromName("flat"));
    if (pathname === "/v1/files") {
      if (request.method === "GET") return flat.fetch(request);
      if (request.method === "DELETE") return phone ? flat.fetch(request) : say(403, "Стерти може лише телефон");
      return say(405, "Не підтримується");
    }
    const path = pathname.startsWith("/v1/files/") ? pathname.slice(10) : "";
    if (!FILE.test(path)) return say(404, "Немає такого файла");
    if (request.method === "GET") return flat.fetch(request);
    if (request.method !== "PUT") return say(405, "Не підтримується");
    if (!phone && !EDITABLE.test(path)) return say(403, "Цей файл пише лише телефон");
    const size = request.headers.get("content-length");
    if (size === null) return say(411, "Невідомий розмір");
    if (Number(size) > LIMIT) return say(413, "Завеликий файл");
    return flat.fetch(request);
  },
};

export class Flat extends DurableObject {
  constructor(ctx, env) {
    super(ctx, env);
    this.sql = ctx.storage.sql;
    this.sql.exec(`
      CREATE TABLE IF NOT EXISTS files (path TEXT PRIMARY KEY, tag INTEGER NOT NULL, size INTEGER NOT NULL);
      CREATE TABLE IF NOT EXISTS parts (path TEXT NOT NULL, n INTEGER NOT NULL, data BLOB NOT NULL, PRIMARY KEY (path, n)) WITHOUT ROWID;
      CREATE TABLE IF NOT EXISTS counter (id INTEGER PRIMARY KEY, value INTEGER NOT NULL);
      INSERT OR IGNORE INTO counter VALUES (0, 0);`);
  }

  tag(path) {
    const row = this.sql.exec("SELECT tag FROM files WHERE path = ?", path).toArray()[0];
    return row && String(row.tag);
  }

  async fetch(request) {
    const path = new URL(request.url).pathname.slice(10);
    if (!path && request.method === "DELETE") {
      // Лічильник версій лишається, щоб старі позначки ніколи не збіглися з новими файлами.
      this.ctx.storage.transactionSync(() => {
        this.sql.exec("DELETE FROM parts");
        this.sql.exec("DELETE FROM files");
      });
      return say(200, "Стерто");
    }
    if (!path) {
      const files = {};
      for (const row of this.sql.exec("SELECT path, tag FROM files")) files[row.path] = String(row.tag);
      return Response.json(files, { headers: { "cache-control": "no-store" } });
    }
    if (request.method === "GET") {
      const tag = this.tag(path);
      if (!tag) return say(404, "Немає такого файла");
      const parts = this.sql.exec("SELECT data FROM parts WHERE path = ? ORDER BY n", path).toArray();
      return new Response(new Blob(parts.map((p) => p.data)), {
        headers: { "x-tag": tag, "cache-control": "no-store", "content-type": "application/octet-stream" },
      });
    }

    const data = await request.arrayBuffer();
    if (data.byteLength > LIMIT) return say(413, "Завеликий файл");
    if (path.endsWith(".json")) {
      try { JSON.parse(new TextDecoder("utf-8", { fatal: true }).decode(data)); } catch { return say(422, "Це не JSON"); }
    }
    // Від читання версії до запису немає жодного await, тож ніхто не встигне вклинитися.
    if ((request.headers.get("x-replaces") ?? "none") !== (this.tag(path) ?? "none")) return say(409, "Файл уже змінили");
    const tag = this.ctx.storage.transactionSync(() => {
      const { value } = this.sql.exec("UPDATE counter SET value = value + 1 RETURNING value").one();
      this.sql.exec("DELETE FROM parts WHERE path = ?", path);
      for (let n = 0; n * PART < data.byteLength; n++) {
        this.sql.exec("INSERT INTO parts VALUES (?, ?, ?)", path, n, data.slice(n * PART, (n + 1) * PART));
      }
      this.sql.exec("INSERT OR REPLACE INTO files VALUES (?, ?, ?)", path, value, data.byteLength);
      return String(value);
    });
    return new Response(null, { status: 204, headers: { "x-tag": tag } });
  }
}
