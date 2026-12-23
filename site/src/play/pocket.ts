/** The document in the phone hangs on a band. Pull as you like, it goes back in. */
import { bubbles } from './bubbles';

const pocket = document.querySelector<HTMLElement>('.pocket')!;
const paper = pocket.querySelector<HTMLButtonElement>('.file-out')!, phone = pocket.querySelector<HTMLElement>('.case')!;
const band = pocket.querySelector<SVGPathElement>('.band path')!, words = pocket.querySelector('[role=status]')!;
const still = matchMedia('(prefers-reduced-motion: reduce)').matches;
const far = 300;
let x = 0, y = 0, vx = 0, vy = 0, held = false, running = 0, before = 0, out = false, dragged = false;

paper.disabled = false;

function draw() {
  paper.style.transform = `translate(${x.toFixed(1)}px, ${y.toFixed(1)}px) rotate(${(x * 0.07).toFixed(2)}deg)`;
  // Coming home, it knocks on the phone.
  phone.style.transform = y > 0 ? `translateY(${(y * 0.35).toFixed(1)}px)` : '';
  const wide = pocket.offsetWidth / 2, [tx, ty] = [wide + x, paper.offsetHeight + y - 14], from = phone.offsetTop + 24;
  const long = Math.hypot(tx - wide, ty - from), up = ty < from;
  band.setAttribute('d', up || Math.abs(x) > 90 ? `M${wide} ${from}Q${wide + x * 0.2} ${(from + ty) / 2} ${tx} ${ty}` : '');
  band.setAttribute('stroke-width', `${Math.max(3, 9 - long / 55).toFixed(1)}`);
}

function frame(now: number) {
  const time = Math.min(0.032, (now - before) / 1000);
  before = now;
  for (let i = 0; i < 4 && !held; i++) {
    const step = time / 4, was = y;
    vx += (-190 * x - 9 * vx) * step;
    vy += (-190 * y - 9 * vy) * step;
    x += vx * step;
    y += vy * step;
    // The bottom of the phone is as far as it goes.
    if (y > 26) [y, vy] = [26, -vy * 0.35];
    if (out && was < 0 && y >= 0) home();
  }
  draw();
  running = !held && Math.hypot(x, y) < 0.3 && Math.hypot(vx, vy) < 4 ? 0 : requestAnimationFrame(frame);
  if (!running) paper.style.transform = phone.style.transform = '';
}
function go() {
  if (running) return;
  before = performance.now();
  running = requestAnimationFrame(frame);
}
function home() {
  out = false;
  bubbles(pocket, pocket.offsetWidth / 2, phone.offsetTop, 9);
  words.textContent = 'And it’s back in. Your files stay on your device.';
}

paper.addEventListener('pointerdown', (e) => {
  if (e.button) return;
  held = true;
  dragged = false;
  pocket.classList.add('pulled');
  vx = vy = 0;
  const from = [e.clientX - x, e.clientY - y];
  paper.setPointerCapture(e.pointerId);
  const move = (m: PointerEvent) => {
    const dx = m.clientX - from[0], dy = Math.min(m.clientY - from[1], 20), away = Math.hypot(dx, dy) || 1;
    // The further it goes, the harder it gets.
    dragged ||= away > 12;
    const real = far * (1 - Math.exp(-away / far));
    [x, y] = [(dx / away) * real, (dy / away) * real];
    out ||= y < -60 || Math.abs(x) > 60;
    go();
  };
  const done = () => {
    held = false;
    paper.removeEventListener('pointermove', move);
    if (still) {
      if (out) home();
      x = y = 0;
    }
    go();
  };
  paper.addEventListener('pointermove', move);
  paper.addEventListener('pointerup', done, { once: true });
  paper.addEventListener('pointercancel', done, { once: true });
});
// By keyboard, or with a tap: a tug.
paper.addEventListener('click', (e) => {
  // Letting go of it is a click too. One from the keyboard has no detail.
  if (dragged && e.detail) return;
  pocket.classList.add('pulled');
  out = true;
  if (still) return home();
  [vx, vy] = [500, -3100];
  go();
});

new IntersectionObserver((seen, watch) => {
  if (!seen.some((s) => s.isIntersecting)) return;
  watch.disconnect();
  pocket.classList.add('seen');
}, { threshold: 0.6 }).observe(phone);
