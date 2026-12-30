// Те саме сховище на своєму комп'ютері, для тестів. Дані живуть лише в пам'яті.
import { Miniflare, convertV4MiniflareOptions } from "miniflare";

export const PHONE = "phone-test-key-phone-test-key-0000", EDITOR = "editor-test-key-editor-test-key-00";
export const start = (port = 0) =>
  new Miniflare(convertV4MiniflareOptions({
    modules: true, scriptPath: "worker.js", compatibilityDate: "2026-12-01", port,
    durableObjects: { FLAT: { className: "Flat", useSQLite: true } },
    bindings: { PHONE_KEY: PHONE, EDITOR_KEY: EDITOR },
  }));

if (process.argv[2]) {
  const mf = start(Number(process.argv[2]));
  console.log("Готово:", String(await mf.ready));
}
