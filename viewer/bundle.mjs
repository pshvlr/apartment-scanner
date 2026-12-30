// Збирає index.html з усіма бібліотеками в один файл: node bundle.mjs <куди>. Він працює без інтернету.
import { build } from 'esbuild';
import { readFileSync, writeFileSync } from 'node:fs';

const here = new URL('.', import.meta.url).pathname;
let page = readFileSync(here + 'index.html', 'utf8');
const script = page.match(/<script type="module">([\s\S]*?)<\/script>/);
if (!script) throw new Error('Не знайшов скрипт в index.html');
const out = await build({
  stdin: { contents: script[1], resolveDir: here, loader: 'js' },
  bundle: true, minify: true, format: 'iife', write: false, target: 'safari17', legalComments: 'inline',
});
const code = out.outputFiles[0].text.replaceAll('</script', '<\\/script');
page = page
  .replace(script[0], () => `<script>${code}</script>`)
  .replace(/<script type="importmap">.*?<\/script>\n?/s, '')
  .replace(/<link rel="stylesheet"[^>]*>\n?/, '');
if (/https?:\/\/(cdn|fonts)/.test(page)) throw new Error('Лишилося посилання на інтернет');
writeFileSync(process.argv[2] || here + 'viewer.html', page);
