// Serves the pages beside this file, runs the real check on each, and compares what it says with what it must say.
import { execFile } from 'node:child_process';
import { readFile } from 'node:fs/promises';
import { createServer } from 'node:http';
import { fileURLToPath } from 'node:url';

const CHECK = fileURLToPath(new URL('../../.github/actions/safari-layout/check.mjs', import.meta.url));
const folder = new URL('./pages/', import.meta.url);
const EXPECTED = {
  '/clean': [],
  '/ratio-min-height': [/ at 820x1180: .*wider than its column/, / at 390x844: .*wider than its column/],
  '/ratio-margin-grid': [/ at 1133x744: .*wider than its column/, / at 1024x768: .*wider than its column/],
  '/crossing': [/ at 1133x744: .*lie over each other/, / at 390x844: .*lie over each other/],
  '/sideways': [/ at 1133x744: the page scrolls sideways/, / at 390x844: the page scrolls sideways/],
  '/turned': [/ at turned-upright: .*(sideways|wider)/],
  '/no-styles': [/ at 1133x744: the page has no styles/],
  '/gone': [/ at 1133x744: answered 404/],
};
// These may only be found where they are.
const SILENT = { '/turned': / at \d+x\d+:/ };

const server = createServer(async (request, response) => {
  const place = new URL(request.url, 'http://local').pathname;
  if (place === '/sitemap.xml') {
    const places = ['/clean', '/shop/one', '/shop/two', '/shop/three'];
    return response.end(`<urlset>${places.map((one) => `<url><loc>https://site.example${one}</loc></url>`).join('')}</urlset>`);
  }
  const file = place.startsWith('/shop/') ? 'clean' : place.slice(1);
  const page = /^[\w-]+$/.test(file) ? await readFile(new URL(`${file}.html`, folder)).catch(() => null) : null;
  response.writeHead(page || place === '/' ? 200 : 404, {
    'content-type': 'text/html',
    'content-security-policy': "default-src 'self' 'unsafe-inline'; upgrade-insecure-requests",
  });
  response.end(page ?? 'nothing');
});
await new Promise((done) => server.listen(0, '127.0.0.1', done));
const url = `http://127.0.0.1:${server.address().port}`;
const run = (pages) =>
  new Promise((done) => {
    execFile(process.execPath, [CHECK], { env: { ...process.env, LAYOUT_URL: url, LAYOUT_PAGES: pages } }, (error, text, wrong) =>
      done({ code: error ? error.code : 0, text: text + wrong }),
    );
  });

let bad = 0;
const say = (good, what, text) => {
  console.log(`${good ? 'ok  ' : 'FAIL'} ${what}${good ? '' : `\n${text}`}`);
  if (!good) bad += 1;
};
for (const [place, wanted] of Object.entries(EXPECTED)) {
  const { code, text } = await run(place);
  const good = code === (wanted.length ? 1 : 0) && wanted.every((one) => one.test(text)) && !SILENT[place]?.test(text);
  say(good, place, text);
}
// Without a list the pages come from the sitemap, one of each type.
const { code, text } = await run('');
say(code === 0 && text.includes('2 pages, 12 looks, 0 with faults'), 'one page of each type from the sitemap', text);
server.close();
process.exit(bad ? 1 : 0);
