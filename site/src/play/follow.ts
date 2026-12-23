/** Under water a fish comes to see who is there. It keeps behind the words. */
import { bubbles } from './bubbles';

const sea = document.querySelector<HTMLElement>('.private')!, fish = sea.querySelector<SVGElement>('.fish')!;
let x = -260, y = 200, vx = 0, vy = 0, tx = 0, ty = 0, side = 1, turn = 1, lean = 0;
let running = 0, before = 0, seen = false;

function frame(now: number) {
  const time = Math.min(0.04, (now - before) / 1000);
  before = now;
  const dx = tx - x, dy = ty - y, away = Math.hypot(dx, dy) || 1;
  // It stops a little way off, so that it isn't under the finger.
  const want = Math.min(620, Math.max(0, away - 95) * 2.4), ease = 1 - Math.exp(-time * 3.2);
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
function swim(clientX: number, clientY: number) {
  const box = sea.getBoundingClientRect();
  [tx, ty] = [Math.min(box.width - 60, Math.max(60, clientX - box.left)), Math.min(box.height - 90, Math.max(70, clientY - box.top))];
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
    // It swims in by itself, and waits at the edge of the text.
    const box = sea.getBoundingClientRect();
    y = 60;
    swim(box.left + box.width * (box.width < 900 ? 0.8 : 0.52), box.top + (box.width < 900 ? 90 : 130));
  }, { threshold: 0.1 }).observe(sea);
}
