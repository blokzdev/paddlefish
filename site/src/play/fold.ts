/** Scrolling folds the sheet, and scrolling back unfolds it. */
import { shape } from './shapes';

const fold = document.querySelector<SVGElement>('.folding')!;
const paths = fold.querySelectorAll('.paper'), halves = fold.querySelectorAll<SVGElement>('.turned');
const part = (p: number, from: number, to: number) => {
  const t = Math.min(1, Math.max(0, (p - from) / (to - from)));
  return t * t * (3 - 2 * t);
};
let last = -1;

function draw() {
  const { top, height } = fold.getBoundingClientRect();
  const p = Math.min(1, Math.max(0, (innerHeight * 0.92 - top - height / 2) / (innerHeight * 0.5)));
  if (p === last) return;
  last = p;
  const formed = part(p, 0.25, 0.75), bent = part(p, 0.05, 0.4) - part(p, 0.45, 0.85);
  paths.forEach((path) => path.setAttribute('d', shape(formed)));
  halves.forEach((half) => (half.style.transform = `scaleY(${1 - bent * 0.72})`));
  fold.style.setProperty('--p', `${formed}`);
  fold.style.setProperty('--turn', `${-42 * part(p, 0.55, 1)}deg`);
}

if (!matchMedia('(prefers-reduced-motion: reduce)').matches) {
  let asked = 0;
  const ask = () => (asked ||= requestAnimationFrame(() => { asked = 0; draw(); }));
  new IntersectionObserver((seen) => {
    const inSight = seen.some((s) => s.isIntersecting);
    (inSight ? addEventListener : removeEventListener)('scroll', ask, { passive: true });
    if (inSight) draw();
  }, { rootMargin: '10%' }).observe(fold);
  draw();
}
