/** Under water a fish comes to see who is there. It keeps to the free water, beside the words. */
import { bubbles } from './bubbles';

const sea = document.querySelector<HTMLElement>('.more')!, fish = sea.querySelector<SVGElement>('.fish')!;
const name = sea.querySelector('h2')!, list = sea.querySelector('ul')!, links = sea.querySelector('.else')!;
let x = 0, y = 0, vx = 0, vy = 0, tx = 0, ty = 0, side = 1, turn = 1, lean = 0, near = 0;
let running = 0, before = 0, seen = false;

function frame(now: number) {
  const time = Math.max(0, Math.min(0.04, (now - before) / 1000));
  before = now;
  const dx = tx - x, dy = ty - y, away = Math.hypot(dx, dy) || 1;
  // Where the free water ends it comes in gently, or it would shoot past, behind the rows.
  const want = Math.min(620, Math.max(0, away - near) * (near ? 2.4 : 1.4)), ease = 1 - Math.exp(-time * 3.2);
  vx += ((dx / away) * want - vx) * ease;
  vy += ((dy / away) * want - vy) * ease;
  x += vx * time;
  y += vy * time;
  if (Math.abs(vx) > 24) side = Math.sign(vx);
  turn += (side - turn) * (1 - Math.exp(-time * 9));
  lean += (Math.atan2(vy, Math.abs(vx) + 90) - lean) * (1 - Math.exp(-time * 6));
  fish.style.transform = `translate(${x.toFixed(1)}px, ${y.toFixed(1)}px) translate(-50%, -50%) scaleX(${turn.toFixed(3)}) rotate(${lean.toFixed(3)}rad)`;
  const speed = Math.hypot(vx, vy);
  fish.classList.toggle('swims', speed > 22);
  running = seen && (speed > 3 || want > 6) ? requestAnimationFrame(frame) : 0;
}
const between = (least: number, value: number, most: number) => Math.max(least, Math.min(most, value));
/** Where there is water and nothing to read: under the links, or on a phone beside the title. */
function free() {
  const box = sea.getBoundingClientRect(), rows = list.getBoundingClientRect(), title = name.getBoundingClientRect(), half = fish.clientWidth / 2;
  const wide = rows.left > title.right, middle = (title.right + box.right) / 2 - box.left;
  return wide
    ? { box, wide, left: half, right: rows.left - box.left - half - 40, top: links.getBoundingClientRect().bottom - box.top + half * 0.6, bottom: rows.bottom - box.top - half * 0.3 }
    : { box, wide, left: middle, right: middle, top: title.top - box.top + title.height / 2, bottom: title.top - box.top + title.height / 2 };
}
function swim(clientX: number, clientY: number) {
  const { box, left, right, top, bottom } = free(), at = [clientX - box.left, clientY - box.top];
  [tx, ty] = [between(left, at[0], right), between(top, at[1], bottom)];
  // It stops a little way off, so that it isn't under the finger.
  near = Math.hypot(tx - at[0], ty - at[1]) < 1 ? 95 : 0;
  go();
}
function go() {
  if (running) return;
  before = performance.now();
  running = requestAnimationFrame(frame);
}

if (!matchMedia('(prefers-reduced-motion: reduce)').matches) {
  sea.addEventListener('pointermove', (e) => swim(e.clientX, e.clientY));
  // While a finger scrolls, only touches tell where it is.
  for (const what of ['touchstart', 'touchmove'] as const) sea.addEventListener(what, (e) => swim(e.touches[0].clientX, e.touches[0].clientY), { passive: true });
  sea.addEventListener('pointerdown', (e) => {
    if ((e.target as Element).closest('a, button')) return;
    const box = sea.getBoundingClientRect();
    bubbles(sea, e.clientX - box.left, e.clientY - box.top, 5);
    swim(e.clientX, e.clientY);
  });
  let first = true;
  new IntersectionObserver(([{ isIntersecting }]) => {
    seen = isIntersecting;
    if (!seen || !first) return;
    first = false;
    // It swims in by itself, from the side where nothing is in its way, and waits.
    const { box, wide, left, right, top, bottom } = free();
    [x, y] = wide ? [-160, bottom] : [box.width + 100, top];
    [tx, ty] = [(left + right) / 2, (top + bottom) / 2];
    go();
  }, { threshold: 0.1 }).observe(sea);
}
