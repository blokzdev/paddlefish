/** Black boxes to pull off a sheet of paper. */
import { bubbles } from './bubbles';

const section = document.querySelector<HTMLElement>('.lift')!;
const strips = [...section.querySelectorAll<HTMLButtonElement>('.strip')];
const paper = section.querySelector<HTMLElement>('.paper')!, fish = section.querySelector<SVGElement>('.fish')!;
const still = matchMedia('(prefers-reduced-motion: reduce)').matches;
const far = 44;

function pull(strip: HTMLButtonElement, x = 0, y = 0, push = 0) {
  const held = document.activeElement === strip;
  section.classList.add('pulled');
  strip.classList.remove('ask', 'held');
  strip.inert = true;
  section.querySelector('[role=status]')!.textContent = `${strip.closest('.row')!.firstElementChild!.textContent}: there’s only a hole.`;
  // Paper sinks slowly, from side to side.
  const turn = x / 14, away = push || (x || 30) * 0.6;
  const sink = Array.from({ length: 9 }, (_, i) => {
    const t = i / 8;
    return { transform: `translate(${x + away * t + Math.sin(t * 9) * 26 * t}px, ${y + 460 * t ** 1.4}px) rotate(${turn + Math.sin(t * 9 + 1) * 24 * t}deg)`, opacity: t < 0.6 ? 1 : (1 - t) / 0.4 };
  });
  strip.animate(still ? { opacity: [1, 0] } : sink, { duration: still ? 200 : 2600, fill: 'forwards' });
  bubbles(paper, strip.closest<HTMLElement>('.row')!.offsetLeft + strip.parentElement!.offsetLeft + strip.offsetWidth / 2, strip.closest<HTMLElement>('.row')!.offsetTop + 26, 5);
  swim(strip);
  if (held) ([...strips.slice(strips.indexOf(strip)), ...strips].find((s) => !s.inert) ?? section.querySelector<HTMLElement>('.again')!).focus({ preventScroll: true });
}

for (const strip of strips) {
  let dragged = false;
  strip.addEventListener('pointerdown', (e) => {
    if (e.button) return;
    dragged = false;
    strip.setPointerCapture(e.pointerId);
    strip.classList.remove('ask');
    strip.classList.add('held');
    let x = 0, y = 0, push = 0;
    const move = (m: PointerEvent) => {
      push = (m.clientX - e.clientX - x) * 12;
      [x, y] = [m.clientX - e.clientX, m.clientY - e.clientY];
      dragged ||= Math.hypot(x, y) > 6;
      strip.style.transform = `translate(${x}px, ${y}px) rotate(${x / 14}deg)`;
    };
    const end = (u: PointerEvent) => {
      strip.removeEventListener('pointermove', move);
      strip.removeEventListener('pointerup', end);
      strip.removeEventListener('pointercancel', end);
      strip.classList.remove('held');
      strip.style.transform = '';
      if (u.type === 'pointerup' && Math.hypot(x, y) > far) pull(strip, x, y, Math.max(-180, Math.min(180, push)));
    };
    strip.addEventListener('pointermove', move);
    strip.addEventListener('pointerup', end);
    strip.addEventListener('pointercancel', end);
  });
  strip.addEventListener('click', () => !dragged && !strip.inert && pull(strip));
}

section.querySelector('.again')!.addEventListener('click', () => {
  strips[0].focus({ preventScroll: true });
  for (const strip of strips) {
    strip.getAnimations().forEach((a) => a.cancel());
    strip.inert = false;
  }
  strips[0].focus({ preventScroll: true });
  section.classList.remove('pulled');
});

// The fish hides behind the sheet, and passes behind each hole that opens.

let side = 1;
const rest = (to: number, y: number) => `translate(${to > 0 ? paper.clientWidth - 128 : -62}px, ${y}px) scaleX(${to})`;
let height = 24;
fish.style.transform = rest(side, height);

function swim(strip: HTMLElement) {
  const y = strip.closest<HTMLElement>('.row')!.offsetTop + 28 - 50;
  const from = rest(side, height), turned = from.replace(/scaleX\(.+\)/, `scaleX(${-side})`);
  side = -side;
  height = y;
  const to = fish.style.transform = rest(side, y);
  if (still) return;
  fish.classList.add('swims');
  fish.animate([{ transform: from }, { transform: turned.replace(/, .+?px\)/, `, ${y}px)`), offset: 0.2 }, { transform: to }], { duration: 2800, easing: 'cubic-bezier(.4, 0, .3, 1)' })
    .onfinish = () => fish.classList.remove('swims');
}

// Once it is in sight, the first box lifts a corner.
new IntersectionObserver((seen, watch) => {
  if (!seen.some((s) => s.isIntersecting)) return;
  watch.disconnect();
  if (!still && !section.classList.contains('pulled')) strips[0].classList.add('ask');
}, { threshold: 1 }).observe(strips[0]);
