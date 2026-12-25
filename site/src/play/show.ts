/** The phone plays short scenes. A finger does on the document what a visitor could do, and presses the same buttons.
 * Whoever taps the phone has it for themselves, as far as the scene has come. */
import { ink, type Point } from './ink';
import { change, device, drag, draw, flat, line, one, page, restart, settle, spans, use } from './try';

type Spot = readonly [x: number, y: number];
/** So many milliseconds. What it starts is told how far it is, from 0 to 1. */
interface Step { long: number; start?: () => void | ((t: number) => void) }

const scenes = document.querySelector<HTMLElement>('.scenes')!;
const picks = [...scenes.querySelectorAll<HTMLButtonElement>('[data-scene]')], play = scenes.querySelector<HTMLButtonElement>('.play')!;
const about = [...scenes.querySelectorAll<HTMLElement>('[data-about]')];
const finger = one('.finger'), take = one<HTMLButtonElement>('.take'), desk = one('.desk'), sheet = one('.sheet');
const insides = ['.bar', '.desk', '.below'].map((part) => one(part));
const still = matchMedia('(prefers-reduced-motion: reduce)').matches;

// What a finger can do

const soft = (t: number) => t * t * (3 - 2 * t);
const mix = (a: number, b: number, t: number) => a + (b - a) * t;
let at: Spot = [0, 0];

function put(x: number, y: number) {
  at = [x, y];
  finger.style.translate = `${x.toFixed(1)}px ${y.toFixed(1)}px`; // As a transform, its scale would stretch the way.
}
/** The upper left corner of the phone's screen, in the window. */
function corner(): Spot {
  const { left, top } = device.getBoundingClientRect();
  return [left + device.clientLeft, top + device.clientTop];
}
/** Where something is on the phone's screen. */
function spot(what: Element, across = 0.5, down = 0.5): Spot {
  const { left, top, width, height } = what.getBoundingClientRect(), [x, y] = corner();
  return [left + width * across - x, top + height * down - y];
}

const wait = (long: number): Step => ({ long });
const does = (what: () => void, long = 60): Step => ({ long, start: () => void what() });
const down = does(() => finger.classList.add('down'), 140), up = does(() => finger.classList.remove('down'), 200);
const leave = does(() => finger.classList.remove('on', 'down'), 240);
const go = (to: () => Spot, long = 560): Step => ({
  long,
  start() {
    finger.classList.add('on');
    const from = at, end = to();
    return (t) => put(mix(from[0], end[0], soft(t)), mix(from[1], end[1], soft(t)));
  },
});
const tap = (what: () => HTMLElement, press = () => what().click()): Step[] => [go(() => spot(what())), down, does(press), up];
const tool = (name: string) => tap(() => one(`.dock [data-tool=${name}]`));
/** The finger pushes the page up, or down again. */
const push = (by: number, long: number): Step => ({
  long,
  start() {
    const from = desk.scrollTop, end = Math.min(desk.scrollHeight - desk.clientHeight, Math.max(0, from + by)), [x, y] = at;
    return (t) => {
      desk.scrollTop = mix(from, end, soft(t));
      put(x, y - (end - from) * soft(t));
    };
  },
});
/** Scrolls until something is so far below the upper edge, or no further than it takes to have it above the dock. */
const reach = (what: string, room?: number): Step => ({
  long: 850,
  start() {
    const from = desk.scrollTop, below = spot(one(what), 0, room === undefined ? 1 : 0)[1] - spot(desk, 0, 0)[1];
    const end = room === undefined ? Math.max(from, from + below - desk.clientHeight + 160) : from + below - room;
    return (t) => (desk.scrollTop = mix(from, end, soft(t)));
  },
});

const word = (text: string) => flat().findIndex((w) => w.text.startsWith(text));
/** From one word to another, with the finger down. */
const sweep = (from: () => number, to: () => number, long = 850): Step[] => [go(() => spot(spans()[from()], 0.1)), down, {
  long,
  start() {
    const [x, y] = at, [endX, endY] = spot(spans()[to()], 0.85), marks = drag(from());
    return (t) => {
      put(mix(x, endX, soft(t)), mix(y, endY, soft(t)));
      const [left, top] = corner();
      marks.reach(at[0] + left, at[1] + top);
      if (t === 1) marks.done();
    };
  },
}, up];

/** One state after another, as fast as someone types. */
const type = (states: string[], put: (now: string) => void, each = 95): Step => ({
  long: states.length * each,
  start() {
    let last = -1;
    change(() => {});
    return (t) => {
      const now = Math.min(states.length - 1, Math.floor(t * states.length));
      if (now === last) return;
      put(states[(last = now)]);
      draw();
    };
  },
});
const letters = (text: string) => [...text].map((_, i) => text.slice(0, i + 1));
function lift() {
  flat().forEach((w) => delete w.caret);
  draw();
}

// A name as someone would write it, in a box of 250 by 84.
const name = ['M14 70C18 48 24 28 32 12C50 0 74 8 66 26C60 38 44 42 34 42C44 42 52 60 66 65C76 66 82 52 92 47C82 43 74 54 79 62C86 69 98 58 92 47C98 53 106 46 111 34C117 18 119 7 114 8C107 12 106 44 107 62C108 50 119 43 123 51C126 61 114 68 108 62C118 66 128 58 133 47C130 56 130 65 137 63C143 60 147 52 150 47C149 54 148 60 147 65C150 54 158 44 164 48C168 53 161 64 170 63C186 61 210 56 240 40', 'M135 33L138 34'];
const wide = () => Math.min(1, (line.clientWidth - 16) / 250);
const onLine = (x: number, y: number): Spot => {
  const [left, top] = spot(line, 0, 0);
  return [left + 8 + x * wide(), top + 2 + y * wide()];
};
const write = (stroke: number, long: number): Step => ({
  long,
  start() {
    const path = document.createElementNS('http://www.w3.org/2000/svg', 'path');
    path.setAttribute('d', name[stroke]);
    const whole = path.getTotalLength(), points: Point[] = [], by = wide(), all = Math.ceil(whole / 4);
    return (t) => {
      while (points.length <= t * all) {
        const u = points.length / all, { x, y } = path.getPointAtLength(whole * u);
        // Slower here and faster there, as a hand is.
        points.push([8 + x * by, 2 + y * by, u * long + 40 * Math.sin(u * 40)]);
      }
      page.signature[stroke] = ink(points);
      draw();
      const { x, y } = path.getPointAtLength(whole * t);
      put(...onLine(x, y));
    };
  },
});

// The pages, to put in order

const leaves = [...device.querySelectorAll<HTMLElement>('.leaf')];
let order = leaves;
function sort(next: HTMLElement[]) {
  order = next;
  order.forEach((leaf, i) => {
    leaf.style.setProperty('--x', `${i % 2}`);
    leaf.style.setProperty('--y', `${Math.floor(i / 2)}`);
    leaf.querySelector('i')!.textContent = `${i + 1}`;
  });
}
const without = (gone: HTMLElement) => order.filter((leaf) => leaf !== gone);
/** Holds a page and takes it to another place. The others make room. */
const move = (leaf: HTMLElement, to: number): Step[] => [go(() => spot(leaf, 0.5, 0.45)), down, does(() => leaf.classList.add('held'), 260), {
  long: 900,
  start() {
    const [x, y] = at, [endX, endY] = spot(order[to], 0.5, 0.45);
    return (t) => {
      put(mix(x, endX, soft(t)), mix(y, endY, soft(t)));
      leaf.style.translate = `${at[0] - x}px ${at[1] - y}px`;
      if (t < 1) return;
      leaf.classList.remove('held');
      leaf.style.translate = '';
      sort(without(leaf).toSpliced(to, 0, leaf));
    };
  },
}, up];

// The scenes

const fix = (now: string) => Object.assign(flat()[word('so')], { text: `${now},`, caret: now.length });
const add = (now: string) => {
  const words = page.parts[0], hat = words.findIndex((w) => w.text === 'hat');
  words.splice(words[hat - 1].caret ? hat - 1 : hat, words[hat - 1].caret ? 1 : 0, { text: now, caret: now.length });
};
const nothing = () => {};

const plays: Record<string, () => Step[]> = {
  sign: () => [
    wait(600), ...tool('sign'), reach('.name', 70),
    ...tap(() => one('.name'), nothing), type(letters('Robin Vale'), (now) => (page.name = now)), wait(250),
    ...tap(() => one('.lend label:nth-of-type(2) input')), reach('.line'),
    go(() => onLine(14, 70)), down, does(() => change(nothing)), write(0, 2100), up, go(() => onLine(135, 33), 220), down, write(1, 100), up, does(settle), leave,
  ],
  edit: () => [
    wait(500), ...tool('edit'),
    ...tap(() => spans()[word('sokcs')], nothing), type(['sokcs', 'sokc', 'sok', 'so', 'soc', 'sock', 'socks'], fix, 190), does(lift, 350),
    ...tap(() => spans()[word('hat')], nothing), type(letters('sun'), add, 210), wait(600), does(lift), leave,
  ],
  mark: () => [
    wait(500), ...sweep(() => word('something'), () => word('eat.')),
    ...tap(() => one('[data-color=green]')), ...sweep(() => word('back'), () => word('supper.')),
    ...tap(() => one('[data-color=pink]')), ...sweep(() => word('Maya'), () => word('Lindqvist'), 600), leave,
  ],
  redact: () => [wait(500), ...tool('redact'), wait(250), ...tap(() => one('.find')), wait(900), ...tap(() => one('.cut')), leave],
  scan: () => [
    {
      long: 1500,
      start() {
        const room = device.clientHeight - 122, high = sheet.offsetHeight;
        sheet.style.setProperty('--small', `${Math.min(0.72, (room - 110) / high)}`);
        sheet.style.setProperty('--down', `${room / 2 - 14 - high / 2}px`);
        device.classList.add('camera');
        return (t) => sheet.style.setProperty('--sway', `${(Math.sin(t * 5) * 1.6).toFixed(2)}deg`);
      },
    },
    does(() => device.classList.add('found'), 600),
    go(() => spot(one('.shutter'), 0.5, 0.46)), down,
    does(() => {
      if (!still) one('.flash').animate([{ opacity: 0.85 }, { opacity: 0 }], { duration: 420, easing: 'ease-out' });
      device.classList.remove('camera', 'found');
    }), up, leave, wait(500),
    // It reads the words, a few at a time.
    { long: 1600, start: () => (t) => spans().forEach((span, i, { length }) => span.classList.toggle('seen', i < t * (length + 12) && i > t * (length + 12) - 12)) },
  ],
  pages: () => [
    does(() => {
      leaves.forEach((leaf) => leaf.classList.remove('picked', 'gone'));
      sort(leaves);
      device.classList.add('sorting');
    }, 700),
    ...move(one('.leaf.list'), 1), wait(500),
    ...tap(() => one('.leaf.blank'), () => one('.leaf.blank').classList.add('picked')), wait(200),
    ...tap(() => one('.bin'), () => {
      one('.leaf.blank').classList.add('gone');
      sort(without(one('.leaf.blank')));
    }), leave,
  ],
  read: () => [
    wait(400), go(() => [device.clientWidth * 0.66, device.clientHeight * 0.66]), down, push(280, 1300), up, wait(300), down, push(-280, 900), up,
    ...tool('view'), ...tap(() => one('[data-paper-is=warm]')), wait(500), ...tap(() => one('[data-paper-is=night]')), leave,
  ],
};
/** How long the end of a scene stays, before the next one. */
const rest = 2000;

// The clock. It stands still while the phone is out of sight.

let scene = -1, steps: Step[] = [], step = 0, begun = 0, spent = 0, whole = 1;
let each: ((t: number) => void) | void, started = false;
let playing = false, inSight = false, onward = true, running = 0, before = 0;

/** Does everything that is due by now. True when the scene is over. */
function advance() {
  for (; step < steps.length; step++, started = false) {
    const { long, start } = steps[step];
    if (!started) [each, started] = [start?.(), true];
    each?.(Math.min(1, (spent - begun) / long));
    if (spent < begun + long) return false;
    begun += long;
  }
  return true;
}
function frame(now: number) {
  spent += Math.max(0, Math.min(50, now - before));
  before = now;
  const over = advance();
  picks[scene].style.setProperty('--done', `${Math.min(1, spent / whole)}`);
  running = 0;
  if (over && !onward) pause();
  else if (over && spent > whole + rest) scene + 1 < picks.length ? begin(scene + 1) : pause();
  wake(now);
}
/** A frame's own time can lie before the end of the one before it, so from frame to frame only those times count. */
function wake(from = performance.now()) {
  if (running || !playing || !inSight) return;
  before = from;
  running = requestAnimationFrame(frame);
}

function clear() {
  device.classList.remove('camera', 'found', 'sorting');
  finger.classList.remove('on', 'down');
  spans().forEach((span) => span.classList.remove('seen'));
  lift();
}
function tell(id: string) {
  take.firstElementChild!.textContent = id === 'pages' ? 'Open the document' : 'Try it yourself';
  about.forEach((one) => one.classList.toggle('now', one.dataset.about === id));
  picks.forEach((pick) => (pick.ariaPressed = `${pick.dataset.scene === id}`));
}
function begin(which: number) {
  scene = which;
  const id = picks[which].dataset.scene!;
  clear();
  restart();
  device.classList.add('showing');
  insides.forEach((part) => (part.inert = true));
  desk.scrollTop = 0;
  put(device.clientWidth * 0.7, device.clientHeight * 0.8);
  tell(id);
  steps = plays[id]();
  [step, begun, spent, started] = [0, 0, 0, false];
  whole = steps.reduce((sum, { long }) => sum + long, 0);
  if (still) {
    // Asked for no motion, it shows how the scene ends.
    spent = whole;
    advance();
    picks[scene].style.setProperty('--done', '1');
    return;
  }
  desk.animate([{ opacity: 0 }, { opacity: 1 }], 320);
  playing = true;
  shown();
}
function pause() {
  playing = false;
  cancelAnimationFrame(running);
  running = 0;
  shown();
}
function shown() {
  device.classList.toggle('playing', playing);
  play.classList.toggle('on', playing);
  play.ariaLabel = playing ? 'Pause' : 'Play';
  wake();
}

/** Whoever wants to see something should have the phone in sight. */
function bring() {
  const { top, bottom } = device.getBoundingClientRect();
  if (top < 0 || bottom > innerHeight) scenes.scrollIntoView({ block: 'end' });
}
for (const [i, pick] of picks.entries()) pick.addEventListener('click', () => {
  onward = false; // Whoever picks one wants to look at that one.
  begin(i);
  bring();
});
play.addEventListener('click', () => {
  if (playing) return pause();
  onward = true;
  bring();
  if (!device.classList.contains('showing') || step >= steps.length) return begin((scene + 1) % picks.length);
  playing = true;
  shown();
});

/** From here on the document belongs to the visitor, and the tap that took it counts. */
take.addEventListener('click', (e) => {
  pause();
  clear();
  settle();
  device.classList.remove('showing');
  insides.forEach((part) => (part.inert = false));
  tell('own');
  const under = e.detail ? document.elementFromPoint(e.clientX, e.clientY)?.closest<HTMLElement>('.device button, .device input') : null;
  if (under) under.click();
  else one('.dock [aria-pressed=true]').focus({ preventScroll: true, focusVisible: !e.detail } as FocusOptions);
});
one('.back').addEventListener('click', () => {
  onward = true;
  begin(scene);
  take.focus({ preventScroll: true, focusVisible: false } as FocusOptions);
});

use('mark');
take.disabled = false;
begin(0);
new IntersectionObserver(([{ isIntersecting }]) => {
  inSight = isIntersecting;
  wake();
}, { threshold: 0.6 }).observe(device);
