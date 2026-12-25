// Opens every page of the built site the way Vercel serves it (vercel.json), at two sizes and in light and dark, and
// complains about anything broken: links, blocked or missing files, text that is hard to read, pages that scroll sideways.
// Uses everything on the first page (play.js), and reads it once without scripts.
// Run: npm test, which does this for the site before and after a release. CHROME is the browser to use, if it isn't an
// installed Chrome.
import { AxeBuilder } from '@axe-core/playwright';
import { existsSync, readdirSync, readFileSync, statSync } from 'node:fs';
import { createServer } from 'node:http';
import { extname, join } from 'node:path';
import { chromium } from 'playwright-core';
import { names, play, read, scan, show } from './play.js';

const root = new URL('.', import.meta.url).pathname;
const dist = join(root, process.env.DIST ?? 'dist');
const rules = JSON.parse(readFileSync(join(root, 'vercel.json'), 'utf8')).headers;
const types = { '.html': 'text/html; charset=utf-8', '.css': 'text/css', '.js': 'text/javascript', '.svg': 'image/svg+xml', '.xml': 'text/xml', '.txt': 'text/plain' };

/** The file for a path, with clean addresses. */
function fileFor(path) {
  if (path === '/') return join(dist, 'index.html');
  for (const file of [join(dist, path), join(dist, `${path}.html`)]) {
    if (existsSync(file) && statSync(file).isFile()) return file;
  }
  return null;
}

const server = createServer((request, response) => {
  const path = new URL(request.url, 'http://here').pathname;
  const file = fileFor(path) ?? join(dist, '404.html');
  for (const { source, headers } of rules) {
    if (new RegExp(`^${source}$`).test(path)) for (const { key, value } of headers) response.setHeader(key, value);
  }
  response.statusCode = fileFor(path) ? 200 : 404;
  response.setHeader('Content-Type', types[extname(file)] ?? 'application/octet-stream');
  response.end(readFileSync(file));
});
await new Promise((done) => server.listen(0, done));
const here = `http://localhost:${server.address().port}`;

const problems = [];
// Not when a pointer is on a link either.
for (const file of readdirSync(join(dist, '_astro'))) if (file.endsWith('.css') && /underline/.test(readFileSync(join(dist, '_astro', file), 'utf8'))) problems.push(`${file} underlines something`);
const browser = await chromium.launch(process.env.CHROME ? { executablePath: process.env.CHROME } : { channel: 'chrome' });
const map = readFileSync(join(dist, 'sitemap-0.xml'), 'utf8');
const paths = [...map.matchAll(/<loc>https:\/\/www\.paddlefish\.app(.*?)<\/loc>/g)].map(([, path]) => path || '/');
const links = new Map(), anchors = new Map(), titles = new Map();

async function look(path, { width, colorScheme, moves = false, scripts = true, only }) {
  const touch = width < 800;
  const context = await browser.newContext({
    viewport: { width, height: 900 }, colorScheme, reducedMotion: moves ? 'no-preference' : 'reduce', hasTouch: touch, javaScriptEnabled: scripts,
  });
  // On a busy device a frame is told a time from before the last one ended.
  if (moves) await context.addInitScript(() => {
    const ask = requestAnimationFrame.bind(window);
    window.requestAnimationFrame = (draw) => ask((now) => draw(now - 30));
  });
  const page = await context.newPage();
  page.setDefaultTimeout(8000);
  const say = (what) => problems.push(`${path} (${width}, ${colorScheme}${moves ? ', moving' : ''}${scripts ? '' : ', no scripts'}): ${what}`);
  page.on('pageerror', (e) => say(e.message));
  page.on('console', (m) => m.type() === 'error' && !(path === '/lost' && m.text().includes('404')) && say(m.text()));
  page.on('request', (r) => r.url().startsWith(here) || say(`asks another server: ${r.url()}`));
  page.on('response', (r) => r.status() >= 400 && path !== '/lost' && say(`${r.status()} for ${r.url()}`));
  await page.goto(here + path);
  const found = await page.evaluate(() => ({
    sideways: document.documentElement.scrollWidth - innerWidth,
    titles: document.querySelectorAll('h1').length,
    title: document.title,
    description: document.querySelector('meta[name=description]')?.content.length ?? 0,
    address: document.querySelector('link[rel=canonical]')?.href,
    data: document.querySelector('script[type="application/ld+json"]')?.textContent ?? '{}',
    links: [...document.querySelectorAll('a[href]')].map((a) => a.getAttribute('href')),
    ids: [...document.querySelectorAll('[id]')].map((e) => e.id),
    lines: [...document.querySelectorAll('a, h1, h2, h3')].filter((e) => getComputedStyle(e).textDecorationLine !== 'none').map((e) => e.textContent.trim()),
  }));
  if (found.lines.length) say(`underlines ${found.lines.slice(0, 3).join(', ')}`);
  if (found.sideways > 0) say(`scrolls sideways by ${found.sideways}`);
  if (found.titles !== 1) say(`has ${found.titles} main titles`);
  if (found.title.length > 70) say(`has a title of ${found.title.length} letters`);
  if ((titles.get(found.title) ?? path) !== path) say(`has the same title as ${titles.get(found.title)}`);
  titles.set(found.title, path);
  if (path !== '/lost' && found.address !== `https://www.paddlefish.app${path}`) say(`gives its address as ${found.address}`);
  const facts = JSON.parse(found.data);
  if (path === '/' && !facts['@graph']?.some((f) => f['@type'] === 'WebSite' && f.name === 'Paddlefish')) say("doesn't tell the site's name");
  if (found.description < 25 || found.description > 165) say(`has a description of ${found.description} letters`);
  anchors.set(path, found.ids);
  for (const link of found.links) if (!/^(https?|mailto):/.test(link)) links.set(link, path);
  const audit = async (when = '') => {
    const { violations } = await new AxeBuilder({ page }).analyze();
    for (const v of violations) say(`${when}${v.help}: ${v.nodes.slice(0, 3).map((n) => n.target.join(' ')).join(' | ')}`);
  };
  if (scripts && !moves) await audit();
  if (path === '/') {
    try {
      if (scripts && (only || !moves)) await show(page, say, { touch, moves, audit: moves ? undefined : audit, only });
      if (scripts && !only) for (const use of [play, scan]) await use(page, say, { touch, moves, audit: moves ? undefined : audit });
      if (!scripts) await read(page, say);
    } catch (e) {
      say(`can't be used: ${e.message.split('\n').slice(0, 3).join(' ')}`);
    }
    if (scripts && !moves) await audit('after using it: ');
  }
  await context.close();
}

const looks = [
  // The scenes take a minute, so several browsers share them.
  ...[1280, 390].flatMap((width) => [names.slice(0, 2), names.slice(2, 4), names.slice(4), undefined].map((only) => ['/', { width, colorScheme: 'light', moves: true, only }])),
  ['/', { width: 1280, colorScheme: 'light', scripts: false }], ['/', { width: 320, colorScheme: 'dark' }], ['/', { width: 1000, colorScheme: 'light' }],
  ...[...paths, '/lost'].flatMap((path) => [[path, { width: 1280, colorScheme: 'light' }], [path, { width: 360, colorScheme: 'dark' }]]),
];
await Promise.all(Array.from({ length: 4 }, async () => {
  for (let next = looks.shift(); next; next = looks.shift()) await look(...next);
}));
for (const [link, from] of links) {
  const [path, anchor] = link.split('#');
  if (path && !fileFor(path)) problems.push(`${from}: links to ${link}, which isn't there`);
  else if (anchor && !anchors.get(path || from)?.includes(anchor)) problems.push(`${from}: ${link} has no such part`);
}
await browser.close();
server.close();
console.log(problems.length ? problems.join('\n') : `${paths.length} pages, all fine.`);
process.exitCode = problems.length ? 1 : 0;
