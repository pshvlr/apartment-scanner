import assert from "node:assert/strict";
import { after, before, test } from "node:test";
import { EDITOR, PHONE, start } from "./local.mjs";

let mf, base;
before(async () => { mf = start(); base = String(await mf.ready) + "v1/files"; });
after(() => mf.dispose());
const call = (method, path, { key = PHONE, body, replaces } = {}) =>
  fetch(base + path, { method, body, headers: { ...(key && { authorization: `Bearer ${key}` }), ...(replaces && { "x-replaces": replaces }) } });
const edits = "/rooms/A-1/edits.json";

test("без ключа нічого не видно", async () => {
  for (const key of [null, "x", PHONE + "x"]) {
    assert.equal((await call("GET", "", { key })).status, 401);
    assert.equal((await call("PUT", edits, { key, body: "{}" })).status, 401);
    assert.equal((await call("DELETE", "", { key })).status, 401);
  }
});

test("великий файл повертається без змін", async () => {
  const body = new Uint8Array(17 * 1024 * 1024 + 7).map((_, i) => (i * 31) >> 3);
  const put = await call("PUT", "/rooms/A-1/mesh.bin", { body });
  assert.equal(put.status, 204);
  const got = await call("GET", "/rooms/A-1/mesh.bin");
  assert.equal(got.headers.get("x-tag"), put.headers.get("x-tag"));
  assert.ok(Buffer.from(body).equals(Buffer.from(await got.arrayBuffer())));
  assert.equal((await call("PUT", "/rooms/A-1/mesh.bin", { body: new Uint8Array(41 * 1024 * 1024) })).status, 413);
});

test("чужу правку не затирає", async () => {
  const tag = (await call("PUT", edits, { body: '{"a":1}' })).headers.get("x-tag");
  assert.equal((await call("PUT", edits, { body: "{}" })).status, 409);
  const two = await Promise.all([1, 2].map((a) => call("PUT", edits, { body: JSON.stringify({ a }), replaces: tag })));
  assert.deepEqual(two.map((r) => r.status).sort(), [204, 409]);
});

test("помічник пише лише правки й налаштування", async () => {
  const key = EDITOR;
  assert.equal((await call("PUT", "/settings.json", { key, body: "{}" })).status, 204);
  for (const path of ["/flat.json", "/rooms/A-1/room.json", "/rooms/A-1/mesh.bin", "/rooms/A-1/photos/a.jpg"]) {
    assert.equal((await call("PUT", path, { key, body: "{}" })).status, 403);
  }
  assert.equal((await call("DELETE", "", { key })).status, 403);
  assert.equal((await call("GET", "/rooms/A-1/mesh.bin", { key })).status, 200);
});

test("дивні шляхи й зіпсований JSON відхиляє", async () => {
  for (const path of ["/x", "/rooms/A/../x.json", "/rooms/A%2F1/edits.json", "/rooms/A/photos/a.html"]) {
    assert.equal((await call("PUT", path, { body: "{}" })).status, 404);
  }
  assert.equal((await call("PUT", "/flat.json", { body: "{ні" })).status, 422);
});

test("стирання прибирає все, а позначки не повторюються", async () => {
  const old = Object.values(await (await call("GET", "")).json()).map(Number);
  assert.ok(old.length > 2);
  assert.equal((await call("DELETE", "")).status, 200);
  assert.deepEqual(await (await call("GET", "")).json(), {});
  const tag = Number((await call("PUT", edits, { body: "{}" })).headers.get("x-tag"));
  assert.ok(tag > Math.max(...old));
});
