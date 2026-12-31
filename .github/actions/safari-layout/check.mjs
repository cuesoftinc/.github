// Opens one page of each type in Safari's engine, fresh at every size, and once more for a turn from landscape to
// upright. Fails when a part leaves its place. Usage: docs/safari-layout.md
import { spawn } from 'node:child_process';
import { mkdirSync, readFileSync } from 'node:fs';
import { createRequire } from 'node:module';
import path from 'node:path';

const BASE = (process.env.LAYOUT_URL || 'http://127.0.0.1:3000').replace(/\/$/, '');
const START = process.env.LAYOUT_START ?? '';
const paths = (text) => (text ?? '').split(/\s+/).filter(Boolean);
const PAGES = paths(process.env.LAYOUT_PAGES);
const ALSO = paths(process.env.LAYOUT_ALSO);
const PICTURES = process.env.LAYOUT_PICTURES || 'layout-pictures';
const WORKERS = Number(process.env.LAYOUT_WORKERS || 4);
const PAGE_LIMIT = 90_000;
// The site's own page for an address that does not exist. It is the one page that may answer 404.
const NOT_FOUND = '/no-such-page-for-the-layout-check';
const SIZES = [[1366, 1024], [1180, 820], [1133, 744], [1024, 768], [820, 1180], [768, 1024], [390, 844], [360, 740]];
const TURN = [[1180, 820], [820, 1180]];

// The browser package is the site's own, so its version is the site's too.
const fromSite = createRequire(path.join(process.cwd(), 'package.json'));
const load = () => {
  for (const name of ['@playwright/test', 'playwright']) {
    try {
      return fromSite(name);
    } catch (error) {
      if (error.code !== 'MODULE_NOT_FOUND') throw error;
    }
  }
  throw new Error('The site has neither @playwright/test nor playwright installed.');
};
const { webkit } = load();
const rules = readFileSync(new URL('./rules.js', import.meta.url), 'utf8').replace(/^(\s*\/\/.*\n)+/, '').trim().replace(/;$/, '');
const sleep = (ms) => new Promise((done) => setTimeout(done, ms));

async function reachable() {
  for (let left = 120; left > 0; left -= 1) {
    try {
      if ((await fetch(BASE, { redirect: 'manual', signal: AbortSignal.timeout(10_000) })).status < 500) return;
    } catch {
      // not up yet
    }
    await sleep(1000);
  }
  throw new Error(`${BASE} did not answer within two minutes.`);
}

async function sitemap(url, depth = 0) {
  const answer = await fetch(url, { signal: AbortSignal.timeout(20_000) });
  if (!answer.ok) throw new Error(`${url} answered ${answer.status}.`);
  const text = await answer.text();
  const places = [...text.matchAll(/<loc>\s*([^<]+?)\s*<\/loc>/g)].map(([, place]) => new URL(place).pathname);
  if (!/<sitemapindex/.test(text) || depth > 1) return places;
  return (await Promise.all(places.map((place) => sitemap(BASE + place, depth + 1)))).flat();
}
// "/a" is a page of its own; "/a/x" and "/a/y" are the same type of page, drawn by one file.
const typeOf = (place) => {
  const parts = place.split('/').filter(Boolean);
  return parts.length < 2 ? place : `${parts.slice(0, -1).join('/')}/*`;
};
const onePerType = (places) => [...new Map(places.toReversed().map((place) => [typeOf(place), place])).values()].toReversed();

async function settle(page) {
  // Pictures far down load only when they come near.
  await page.evaluate(async () => {
    for (let y = 0; y < document.documentElement.scrollHeight; y += innerHeight) {
      scrollTo(0, y);
      await new Promise((done) => setTimeout(done, 80));
    }
    scrollTo(0, 0);
    await document.fonts.ready;
  });
  await page.waitForLoadState('networkidle', { timeout: 8000 }).catch(() => {});
  // A movement tied to the scroll position counts as running for ever, yet stands still while nobody scrolls.
  await page.waitForFunction(
    () =>
      !document
        .getAnimations()
        .some((one) => one.timeline === document.timeline && one.playState === 'running' && one.effect?.getComputedTiming().endTime !== Infinity),
    undefined,
    { timeout: 10_000 },
  );
  await page.waitForTimeout(200);
}

async function look(browser, place, sizes, label) {
  const [width, height] = sizes[0];
  const context = await browser.newContext({ viewport: { width, height }, baseURL: BASE });
  try {
    const page = await context.newPage();
    const local = new URL(BASE).protocol === 'http:';
    await page.route('**/*', async (route) => {
      const request = route.request();
      // Nothing is posted, and from other addresses only what a page is drawn with is read: no script, so no visit counter.
      if (!['GET', 'HEAD'].includes(request.method())) return route.abort();
      const outside = new URL(request.url()).origin !== new URL(BASE).origin;
      if (outside && !['stylesheet', 'font', 'image'].includes(request.resourceType())) return route.abort();
      if (!local || !request.isNavigationRequest() || outside) return route.continue();
      // A site asks for https. Its test address has none, and Safari's engine would then load no styles at all.
      const answer = await route.fetch();
      const headers = answer.headers();
      const policy = headers['content-security-policy'];
      if (policy) headers['content-security-policy'] = policy.replace(/;?\s*upgrade-insecure-requests/, '');
      return route.fulfill({ response: answer, headers });
    });
    const answer = await page.goto(place, { waitUntil: 'load', timeout: 45_000 });
    if (!answer || (answer.status() >= 400 && !(place === NOT_FOUND && answer.status() === 404))) return [`answered ${answer?.status() ?? 'nothing'}`];
    await settle(page);
    for (const [nextWidth, nextHeight] of sizes.slice(1)) {
      await page.setViewportSize({ width: nextWidth, height: nextHeight });
      await page.waitForTimeout(300);
      await settle(page);
    }
    const bare = await page.evaluate(() => {
      const empty = (sheet) => {
        try {
          return sheet.cssRules.length === 0;
        } catch {
          return false; // from another address: there, but not readable
        }
      };
      const wanted = [...document.querySelectorAll('link[rel~="stylesheet"]')].filter((one) => !one.disabled);
      return [...document.styleSheets].every(empty) || wanted.some((one) => !one.sheet || empty(one.sheet));
    });
    if (bare) return ['the page has no styles, so nothing could be measured'];
    const faults = await page.evaluate(`(${rules})()`);
    const file = `${(place === '/' ? 'home' : place.slice(1)).replace(/[^\w-]+/g, '-')}-${label}.png`;
    await page.screenshot({ path: path.join(PICTURES, file), fullPage: true });
    return faults;
  } finally {
    await context.close();
  }
}

const inTime = (work) => {
  let timer;
  const limit = new Promise((_, fail) => {
    timer = setTimeout(() => fail(new Error(`not finished after ${PAGE_LIMIT / 1000} s`)), PAGE_LIMIT);
  });
  return Promise.race([work, limit]).finally(() => clearTimeout(timer));
};

async function main() {
  await reachable();
  const listed = PAGES.length ? PAGES : onePerType(await sitemap(`${BASE}/sitemap.xml`));
  if (listed.length === 0) throw new Error('There is no page to look at: the sitemap is empty.');
  const places = [...new Set([...listed, ...ALSO, ...(PAGES.length ? [] : [NOT_FOUND])])];
  mkdirSync(PICTURES, { recursive: true });
  const jobs = places.flatMap((place) => [
    ...SIZES.map((size) => ({ place, sizes: [size], label: size.join('x') })),
    { place, sizes: TURN, label: 'turned-upright' },
  ]);
  const browser = await webkit.launch();
  let bad = 0;
  const work = async () => {
    for (let job = jobs.shift(); job; job = jobs.shift()) {
      const faults = await inTime(look(browser, job.place, job.sizes, job.label)).catch((error) => [String(error.message).split('\n')[0]]);
      for (const fault of faults) console.log(`::error::${job.place} at ${job.label}: ${fault}`);
      if (faults.length) bad += 1;
    }
  };
  const looks = jobs.length;
  await Promise.all(Array.from({ length: WORKERS }, work));
  await browser.close();
  console.log(`${places.length} pages, ${looks} looks, ${bad} with faults: ${places.join(' ')}`);
  return bad === 0;
}

const server = START ? spawn(START, { shell: true, detached: true, stdio: 'ignore' }) : null;
let good = false;
try {
  good = await main();
} catch (error) {
  console.log(`::error::${error.message}`);
} finally {
  if (server?.pid) {
    try {
      process.kill(-server.pid);
    } catch {
      // it has ended by itself
    }
  }
}
process.exit(good ? 0 : 1);
