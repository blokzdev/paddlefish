/** The river moves with the page: the waves roll, the boat rides them from one side to the other, the sun goes down. */
import { level, water, waves, type Ripple } from './wave';

const between = (x: number, a: number, b: number) => Math.min(b, Math.max(a, x));
const part = (x: number, from: number, to: number) => between((x - from) / (to - from), 0, 1);
const soft = (t: number) => t * t * (3 - 2 * t);
const mix = (a: number, b: number, t: number) => a + (b - a) * t;

function flow(river: HTMLElement) {
  const hero = river.closest<HTMLElement>('.hero'), bar = document.querySelector('header')!;
  const boat = river.querySelector<HTMLElement>('.boat')!, sun = river.querySelector<HTMLElement>('.sun'), light = river.querySelector('.light')!;
  const paths = (['far', 'mid', 'near'] as const).map((name) => [river.querySelector(`.${name}`)!, waves[name]] as const);
  let wide = 1, high = 1, view = 1, end = 0, last = 0, start = 0, long = 1;
  let scroll = scrollY, running = 0, before = 0;
  let ripples: Ripple[] = [];
  let pushed = 0, speed = 0, held = false;

  function measure() {
    [wide, high, view] = [river.offsetWidth, river.offsetHeight, innerHeight];
    last = document.documentElement.scrollHeight - view;
    if (hero) end = hero.getBoundingClientRect().bottom + scrollY - view;
    else {
      const top = river.getBoundingClientRect().top + scrollY;
      start = top - view;
      long = Math.max(1, Math.min(last, top + high) - start);
    }
    wake();
  }

  /** How far the water at x (in hundredths) is lifted by those who touched it. */
  const lifted = (x: number) => ripples.reduce((sum, { x: from, age, strong }) => {
    const away = Math.abs(((x - from) / 100) * wide) - age * 170;
    return sum + strong * Math.exp(-age * 1.5 - (away / 34) ** 2);
  }, 0) / high * 100;

  /** The evening on the water: strips of light below the sun, longer and shorter with the waves. */
  function shine(x: number, size: number, shift: number) {
    const strips = [54, 63, 73, 85].map((y, i) => {
      const long = size * (0.52 - i * 0.085) * (1 + 0.28 * Math.sin(shift * 16 + i * 2.1)), at = x + Math.sin(shift * 11 + i * 1.7) * size * 0.07;
      const deep = level(i < 3 ? waves.mid : waves.near, at, shift) - (i < 3 ? waves.mid : waves.near).y + y;
      return `M${(at - long).toFixed(2)} ${deep.toFixed(2)}Q${at.toFixed(2)} ${(deep - 3.4).toFixed(2)} ${(at + long).toFixed(2)} ${deep.toFixed(2)}Q${at.toFixed(2)} ${(deep + 3.4).toFixed(2)} ${(at - long).toFixed(2)} ${deep.toFixed(2)}Z`;
    });
    light.setAttribute('d', strips.join(''));
  }

  function draw() {
    const shift = scroll / 1500;
    for (const [path, wave] of paths) path.setAttribute('d', water((x) => level(wave, x, shift) - lifted(x) * (wave === waves.mid ? 1 : 0.55)));

    // Screens past the moment in which the document has gone and only the river is left.
    const past = (scroll - end) / view, first = -end / view, small = wide < 1000;
    let x: number;
    if (hero) {
      // Between the words and the phone, if there is room. If not, it waits outside until they have passed.
      const room = wide >= 1200;
      x = mix(room ? 0.5 * wide + 125 : -0.15 * wide, 1.1 * wide, part(past, Math.max(room ? -0.5 : -0.3, first), 0.62));
    } else x = mix(-0.12, 0.74, part(scroll, start, start + long)) * wide;
    const size = boat.offsetWidth;
    if (held) pushed = between(x + pushed, size / 2, wide - size / 2) - x;
    x += pushed;
    const h = (x / wide) * 100, rides = (at: number) => level(waves.mid, at, shift) - lifted(at);
    const slope = ((rides(h + 3) - rides(h - 3)) * high) / (6 * wide);
    boat.style.transform = `translate(${(x - size / 2).toFixed(1)}px, ${((rides(h) / 100) * high - boat.offsetHeight * 0.87).toFixed(1)}px) rotate(${(Math.atan(slope) * 42).toFixed(2)}deg)`;

    if (sun && hero) {
      const size = sun.offsetWidth, sky = small ? -0.55 * size : high - 0.6 * view;
      // It looks over the phone's shoulder. On a small screen there are words all around, so it comes when they have gone.
      const up = small ? soft(part(past, -0.36, -0.06)) : 1;
      const down = soft(part(past, small ? 0 : -0.42, 0.42));
      const aside = -0.05 * wide * down;
      sun.style.transform = `translate(${aside.toFixed(1)}px, ${mix(mix(high * 0.35, sky, up), high * 0.35, down).toFixed(1)}px)`;
      shine((sun.offsetLeft + size / 2 + aside) / wide * 100, (size / wide) * 100, shift);
      const dusk = soft(part(past, Math.max(-0.55, first), 0)).toFixed(3);
      hero.style.setProperty('--dusk', dusk);
      // Further down the page, the bar is in daylight again.
      bar.style.setProperty('--dusk', past < 1 ? dusk : '0');
    }
  }

  function frame(now: number) {
    const time = Math.max(0, Math.min(0.05, (now - before) / 1000));
    before = now;
    const was = scroll;
    scroll += (scrollY - scroll) * (1 - Math.exp(-time * 10));
    if (!held) {
      pushed += speed * time;
      speed *= Math.exp(-time * 1.6);
      pushed *= Math.exp(-Math.abs(scroll - was) / 700);
    }
    ripples = ripples.map((r) => ({ ...r, age: r.age + time })).filter((r) => r.age < 3);
    draw();
    running = held || ripples.length || Math.abs(scrollY - scroll) > 0.4 || Math.abs(speed) > 5 ? requestAnimationFrame(frame) : 0;
  }
  function wake() {
    if (running) return;
    before = performance.now();
    running = requestAnimationFrame(frame);
  }

  measure();
  draw();
  river.classList.add('moves');

  let near = false;
  new IntersectionObserver(([{ isIntersecting }]) => {
    near = isIntersecting;
    scroll = scrollY;
    wake();
  }, { rootMargin: '30% 0px' }).observe(river);
  addEventListener('scroll', () => near && wake(), { passive: true });
  const size = new ResizeObserver(measure);
  size.observe(document.body);
  if (hero) size.observe(hero);

  river.addEventListener('pointerdown', (e) => {
    ripples.push({ x: (e.clientX / wide) * 100, age: 0, strong: 15 });
    wake();
  });
  boat.addEventListener('pointerdown', (e) => {
    if (e.button) return;
    e.preventDefault();
    held = true;
    speed = 0;
    let at = e.clientX, time = e.timeStamp, sent = 0;
    boat.setPointerCapture(e.pointerId);
    const move = (m: PointerEvent) => {
      const by = m.clientX - at;
      pushed += by;
      speed = mix(speed, (by / Math.max(1, m.timeStamp - time)) * 1000, 0.4);
      [at, time] = [m.clientX, m.timeStamp];
      sent += Math.abs(by);
      if (sent > 60) {
        ripples.push({ x: (m.clientX / wide) * 100, age: 0, strong: 7 });
        sent = 0;
      }
      wake();
    };
    const done = () => {
      held = false;
      speed = between(speed, -700, 700);
      boat.removeEventListener('pointermove', move);
      wake();
    };
    boat.addEventListener('pointermove', move);
    boat.addEventListener('pointerup', done, { once: true });
    boat.addEventListener('pointercancel', done, { once: true });
  });
}

if (!matchMedia('(prefers-reduced-motion: reduce)').matches) document.querySelectorAll<HTMLElement>('[data-river]').forEach(flow);
