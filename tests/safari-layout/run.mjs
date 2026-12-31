// Serves the pages beside this file, runs the real check on each, and compares what it says with what it must say.
import { execFile } from 'node:child_process';
import { readFile } from 'node:fs/promises';
import { createServer } from 'node:http';
import { fileURLToPath } from 'node:url';

const CHECK = fileURLToPath(new URL('../../.github/actions/safari-layout/check.mjs', import.meta.url));
const folder = new URL('./pages/', import.meta.url);
const EXPECTED = {
  '/clean': [],
  '/follows-scroll': [],
  '/ratio-min-height': [/ at 820x1180: .*wider than its column/, / at 390x844: .*wider than its column/],
  '/ratio-margin-grid': [/ at 1133x744: .*wider than its column/, / at 1024x768: .*wider than its column/],
  '/ratio-cut': [/ at 1024x768: .*wider than its place/, / at 820x1180: .*wider than its place/, / at 768x1024: .*wider than its place/],
  '/ratio-narrow': [/ at 820x1180: .*narrower than its place/, / at 1180x820: .*narrower than its place/],
  '/only-1366': [/ at 1366x1024: .*(sideways|wider)/],
  '/outside': [],
  '/only-360': [/ at 360x740: .*(sideways|wider)/],
  '/crossing': [/ at 1133x744: .*lie over each other/, / at 390x844: .*lie over each other/],
  '/sideways': [/ at 1133x744: the page scrolls sideways/, / at 390x844: the page scrolls sideways/],
  '/turned': [/ at turned-upright: .*(sideways|wider)/],
  '/no-styles': [/ at 1133x744: the page has no styles/],
  '/gone': [/ at 1133x744: answered 404/],
};
// These may only be found where they are.
const SILENT = { '/turned': / at \d+x\d+:/, '/only-1366': / at (?!1366)/, '/only-360': / at (?!360)/ };

// Another address: nothing may arrive here.
const arrived = [];
const other = createServer((request, response) => {
  arrived.push(request.url);
  response.end();
});
await new Promise((done) => other.listen(0, '127.0.0.1', done));

const server = createServer(async (request, response) => {
  const place = new URL(request.url, 'http://local').pathname;
  if (place === '/sitemap.xml') {
    const places = ['/clean', '/shop/one', '/shop/two', '/shop/three'];
    return response.end(`<urlset>${places.map((one) => `<url><loc>https://site.example${one}</loc></url>`).join('')}</urlset>`);
  }
  const missing = place === '/no-such-page-for-the-layout-check';
  const file = missing || place.startsWith('/shop/') ? 'clean' : place.slice(1);
  const page = /^[\w-]+$/.test(file) ? await readFile(new URL(`${file}.html`, folder)).catch(() => null) : null;
  response.writeHead(!missing && (page || place === '/') ? 200 : 404, {
    'content-type': 'text/html',
    'content-security-policy': "default-src * 'unsafe-inline'; upgrade-insecure-requests",
  });
  response.end(page ? String(page).replaceAll('OUTSIDE', `http://127.0.0.1:${other.address().port}`) : 'nothing');
});
await new Promise((done) => server.listen(0, '127.0.0.1', done));
const url = `http://127.0.0.1:${server.address().port}`;
const run = (pages, also = '') =>
  new Promise((done) => {
    execFile(process.execPath, [CHECK], { env: { ...process.env, LAYOUT_URL: url, LAYOUT_PAGES: pages, LAYOUT_ALSO: also } }, (error, text, wrong) =>
      done({ code: error ? error.code : 0, text: text + wrong }),
    );
  });

let bad = 0;
const say = (good, what, text) => {
  console.log(`${good ? 'ok  ' : 'FAIL'} ${what}${good ? '' : `\n${text}`}`);
  if (!good) bad += 1;
};
// The pages don't depend on each other: three at a time.
const waiting = Object.entries(EXPECTED);
const work = async () => {
  for (let next = waiting.shift(); next; next = waiting.shift()) {
    const [place, wanted] = next;
    const { code, text } = await run(place);
    const good = code === (wanted.length ? 1 : 0) && wanted.every((one) => one.test(text)) && !SILENT[place]?.test(text);
    say(good, place, text);
  }
};
await Promise.all([work(), work(), work()]);
// Without a list the pages come from the sitemap, one of each type.
const { code, text } = await run('', '/clean /ratio-own');
say(code === 0 && text.includes('4 pages, 36 looks, 0 with faults'), 'one page of each type from the sitemap, the pages named beside it, and the not-found page', text);
say(arrived.length === 0, 'no script and no visit reaches another address', arrived.join(' '));
server.close();
other.close();
process.exit(bad ? 1 : 0);
