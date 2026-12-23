/** The document in the first view. It works like one in the app, on what is written in this page and nothing else. */
import { ink, type Point } from './ink';

type Tool = 'mark' | 'sign' | 'edit' | 'redact' | 'view';
interface Word { text: string; color?: string; marked?: boolean; box?: number }
interface Page { parts: Word[][]; name: string; lent: boolean[]; signature: string[]; typed: string; paper: string }

const device = document.querySelector<HTMLElement>('.device')!;
const one = <T extends Element = HTMLElement>(what: string) => device.querySelector<T>(what)!;
const all = <T extends Element = HTMLElement>(what: string) => [...device.querySelectorAll<T>(what)];
const sheet = one('.sheet'), file = document.querySelector<HTMLButtonElement>('.file')!, announce = one('.announce');
const name = one<HTMLInputElement>('.name'), lent = all<HTMLInputElement>('.lend input');
const line = one<HTMLElement>('.line'), pen = one<SVGGElement>('.line g');
const place = document.querySelector<HTMLElement>('.place')!, anew = place.querySelector<HTMLButtonElement>('.anew')!;
const undo = one<HTMLButtonElement>('.undo'), redo = one<HTMLButtonElement>('.redo');
const parts = all('[data-part]');
const finger = matchMedia('(pointer: coarse)').matches;
const still = matchMedia('(prefers-reduced-motion: reduce)').matches;

const typo = 'sokcs';
const split = (text: string): Word[] => (text.match(/\S+/g) ?? []).map((word) => ({ text: word }));
const fresh = (): Page => ({ parts: written.map(split), name: '', lent: lent.map(() => false), signature: [], typed: '', paper: 'white' });
const written = parts.map((part) => part.textContent!);
let page = fresh();
let past: string[] = [], future: string[] = [];
let tool: Tool = 'mark';
let color = 'yellow';
let cursor = -1;
let editing: HTMLElement | null = null;

// What is on the page

const flat = () => page.parts.flat();
const signed = () => page.signature.length > 0 || page.typed !== '';
const spans = () => all('.word');

function draw() {
  parts.forEach((part, p) => {
    if (part === editing) return;
    part.replaceChildren(...page.parts[p].map((word, i, words) => {
      const span = document.createElement('span');
      const alike = (other?: Word) => other && (word.color ? other.color === word.color : word.marked ? other.marked : word.box && other.box);
      const lit = word.color || word.marked || word.box;
      const joined = lit && alike(words[i + 1]);
      span.className = ['word', word.color && `lit ${word.color}`, word.marked && 'marked', word.box && 'box',
        lit && !alike(words[i - 1]) && 'first', lit && !joined && 'last'].filter(Boolean).join(' ');
      span.textContent = word.text + (joined ? ' ' : '');
      if (word.box) {
        span.style.setProperty('--w', `${word.box}em`);
        span.contentEditable = 'false';
      }
      return joined || i === words.length - 1 ? span : [span, ' '];
    }).flat());
  });
  if (name.value !== page.name) name.value = page.name;
  lent.forEach((box, i) => (box.checked = page.lent[i]));
  pen.replaceChildren(...page.signature.map(stroke));
  if (!settling) fit();
  one('.typed').textContent = page.typed;
  line.classList.toggle('signed', signed());
  sheet.dataset.paper = page.paper;
  all<HTMLButtonElement>('[data-paper-is]').forEach((b) => b.setAttribute('aria-pressed', `${b.dataset.paperIs === page.paper}`));
  undo.disabled = !past.length;
  redo.disabled = !future.length;
  point();
  hint();
}

function stroke(d: string) {
  const path = document.createElementNS('http://www.w3.org/2000/svg', 'path');
  path.setAttribute('d', d);
  return path;
}

function change(how: () => void) {
  past.push(JSON.stringify(page));
  future = [];
  how();
  draw();
}

function go(from: string[], to: string[]) {
  editing?.blur();
  if (!from.length) return;
  to.push(JSON.stringify(page));
  page = JSON.parse(from.pop()!);
  draw();
}

function restart() {
  editing?.blur();
  page = fresh();
  past = [];
  future = [];
  gone = 0;
  use('mark');
}

// Tools

let gone = 0;
const hints: Record<Tool, () => string> = {
  mark: () => (flat().some((w) => w.color) ? 'Drag over more, or tap one to take it off' : 'Drag over a few words'),
  sign: () => (signed() ? 'Signed, and it stays in this window' : `Sign on the line with your ${finger ? 'finger' : 'mouse'}`),
  edit: () => (flat().some((w) => w.text.includes(typo)) ? `${finger ? 'Tap' : 'Click'} the text and fix the typo` : flat().some((w) => /^socks/.test(w.text)) ? 'Fixed, and the lines moved along' : 'Change any words you like'),
  redact: () => (gone ? 'Gone. Not even undo brings it back' : 'Drag over what is private, or let it look'),
  view: () => 'Paper for your eyes',
};

function hint() {
  one(`.tool[data-for=${tool}] p`).textContent = hints[tool]();
  const marked = flat().filter((w, i, words) => w.marked && !words[i - 1]?.marked).length;
  one('.type').textContent = signed() ? 'Clear' : 'Type it';
  one('.places').textContent = marked === 1 ? '1 place marked' : `${marked} places marked`;
  one('.tool[data-for=redact]').classList.toggle('some', marked > 0);
}

function use(next: Tool) {
  editing?.blur();
  if (tool === 'redact' && next !== 'redact') flat().forEach((w) => delete w.marked);
  tool = device.dataset.tool = next;
  all<HTMLButtonElement>('.dock button').forEach((b) => b.setAttribute('aria-pressed', `${b.dataset.tool === next}`));
  all('.tool').forEach((t) => (t.hidden = t.dataset.for !== next));
  const words = next === 'mark' || next === 'redact';
  cursor = -1;
  if (words) sheet.tabIndex = 0;
  else sheet.removeAttribute('tabindex');
  parts.forEach((part) => {
    if (next === 'edit') {
      part.setAttribute('contenteditable', 'plaintext-only');
      if (!part.isContentEditable) part.setAttribute('contenteditable', 'true');
      part.setAttribute('role', 'textbox');
      part.setAttribute('aria-label', 'Text to edit');
    } else {
      part.removeAttribute('contenteditable');
      part.removeAttribute('role');
      part.removeAttribute('aria-label');
    }
  });
  draw();
}

// Words, for highlighting and redacting

function nearest(x: number, y: number, within = Infinity) {
  let best = -1, far = within;
  spans().forEach((span, i) => {
    for (const r of span.getClientRects()) {
      const d = Math.max(r.left - x, 0, x - r.right) + 3 * Math.max(r.top - y, 0, y - r.bottom);
      if (d < far) [best, far] = [i, d];
    }
  });
  return best;
}

/** Marks from one word to another, or takes the mark off a single one that has it. */
function mark(a: number, b: number) {
  const words = flat(), some = words.slice(Math.min(a, b), Math.max(a, b) + 1).filter((w) => !w.box);
  if (a === b && some[0]) {
    if (tool === 'redact' && some[0].marked) return void delete some[0].marked;
    if (tool === 'mark' && some[0].color === color) return void delete some[0].color;
  }
  for (const w of some) tool === 'mark' ? (w.color = color) : (w.marked = true);
}

sheet.addEventListener('pointerdown', (e) => {
  const target = e.target as Element;
  if ((tool !== 'mark' && tool !== 'redact') || e.button || target.closest('input, label, .line')) return;
  const from = nearest(e.clientX, e.clientY, 40);
  if (from < 0) return;
  stop();
  const before = JSON.stringify(page);
  let to = -1;
  const reach = (x: number, y: number) => {
    const next = nearest(x, y);
    if (next === to) return;
    to = next;
    page = JSON.parse(before);
    mark(from, to);
    draw();
  };
  const finish = (e: PointerEvent) => {
    sheet.removeEventListener('pointermove', move);
    if (e.type === 'pointercancel') page = JSON.parse(before);
    else {
      if (to < 0) reach(e.clientX, e.clientY);
      past.push(before);
      future = [];
      say(from);
    }
    draw();
  };
  const move = (e: PointerEvent) => reach(e.clientX, e.clientY);
  sheet.setPointerCapture(e.pointerId);
  sheet.addEventListener('pointermove', move);
  sheet.addEventListener('pointerup', finish, { once: true });
  sheet.addEventListener('pointercancel', finish, { once: true });
  cursor = -1;
  if (e.pointerType === 'mouse') reach(e.clientX, e.clientY);
});

function say(i: number) {
  const w = flat()[i];
  announce.textContent = w.box ? 'Blacked out' : `${w.text}${w.color ? ', highlighted' : w.marked ? ', marked' : ''}`;
}

function point() {
  spans().forEach((span, i) => span.classList.toggle('here', i === cursor));
}

sheet.addEventListener('keydown', (e) => {
  if (e.target !== sheet) return;
  const last = flat().length - 1;
  const starts = page.parts.map((_, p) => page.parts.slice(0, p).flat().length);
  const to = {
    ArrowRight: cursor + 1, ArrowLeft: Math.max(0, cursor - 1), Home: 0, End: last,
    ArrowDown: starts.find((s) => s > cursor) ?? last, ArrowUp: starts.findLast((s) => s < cursor) ?? 0,
  }[e.key];
  if (to !== undefined) {
    cursor = Math.min(to, last);
    point();
  } else if ((e.key === ' ' || e.key === 'Enter') && cursor >= 0) {
    stop();
    change(() => mark(cursor, cursor));
  } else return;
  e.preventDefault();
  say(cursor);
});

one('.find').addEventListener('click', () => {
  const private_ = [/\(\d{3}\) \d{3}-\d{4}/, /\S+@\S+\.\w+/];
  let found = 0;
  change(() => {
    for (const words of page.parts) {
      const text = words.map((w) => w.text).join(' ');
      for (const what of private_) {
        const hit = text.match(what);
        if (!hit) continue;
        found++;
        const first = text.slice(0, hit.index).split(' ').length - 1;
        words.slice(first, first + hit[0].split(' ').length).forEach((w) => (w.marked = true));
      }
    }
  });
  announce.textContent = found ? `Found ${found}: a phone number and an email address` : 'Nothing private found';
  if (!found) one('.tool[data-for=redact] p').textContent = 'No phone numbers or addresses left';
});

one('.cut').addEventListener('click', () => {
  const size = parseFloat(getComputedStyle(parts[0]).fontSize);
  const widths = spans().map((s) => s.getBoundingClientRect().width / size);
  flat().forEach((w, i) => {
    if (!w.marked) return;
    // The letters go for good: out of the page, and out of everything undo could bring back.
    page.parts.forEach((words) => words.includes(w) && (words[words.indexOf(w)] = { text: '█', box: widths[i] }));
    gone++;
  });
  past = [];
  future = [];
  draw();
  announce.textContent = 'Redacted. The words are gone from the page.';
});

all<HTMLButtonElement>('[data-color]').forEach((b) => b.addEventListener('click', () => {
  color = b.dataset.color!;
  all('[data-color]').forEach((other) => other.setAttribute('aria-pressed', `${other === b}`));
}));

// Typing over

/** The new words, with the colors of those that stayed. */
function keep(old: Word[], text: string): Word[] {
  const now = split(text);
  let a = 0, b = 0;
  while (a < now.length && a < old.length && now[a].text === old[a].text) a++;
  while (b < now.length - a && b < old.length - a && now.at(-1 - b)!.text === old.at(-1 - b)!.text) b++;
  return now.map((w, i) => (i < a ? old[i] : i >= now.length - b ? old[old.length - now.length + i] : { text: w.text, color: old[Math.min(i, old.length - b - 1)]?.color }));
}

parts.forEach((part, p) => {
  let before = '';
  part.addEventListener('focus', () => {
    if (tool !== 'edit') return;
    editing = part;
    before = JSON.stringify(page);
  });
  part.addEventListener('beforeinput', (e) => e.inputType.startsWith('insertParagraph') && e.preventDefault());
  part.addEventListener('input', () => {
    page.parts[p] = keep(JSON.parse(before).parts[p], part.textContent!);
    undo.disabled = false;
    hint();
  });
  part.addEventListener('blur', () => {
    if (editing !== part) return;
    editing = null;
    if (JSON.stringify(page) !== before) {
      past.push(before);
      future = [];
    }
    draw();
  });
});

// The form

name.addEventListener('focus', () => use('sign'));
name.addEventListener('change', () => change(() => (page.name = name.value)));
lent.forEach((box, i) => box.addEventListener('change', () => {
  change(() => (page.lent[i] = box.checked));
  if (tool !== 'sign') use('sign');
}));

let settling = 0;
/** A signature may be written as large as one likes. It is made to fit the line, as in the app. */
function fit() {
  const { x, y, width, height } = pen.getBBox();
  if (!width && !height) {
    line.classList.remove('settles');
    return void (pen.style.transform = '');
  }
  const [wide, high] = [line.clientWidth, line.clientHeight];
  const by = Math.min(1, (high - 12) / height, (wide - 12) / width);
  const inside = (from: number, long: number, room: number) => Math.min(room - 6 - long * by, Math.max(6, from + (long * (1 - by)) / 2)) - from * by;
  pen.style.transform = `translate(${inside(x, width, wide)}px, ${inside(y, height, high)}px) scale(${by})`;
}
new ResizeObserver(() => settling || fit()).observe(line);

line.addEventListener('pointerdown', (e) => {
  if (e.button) return;
  e.preventDefault();
  stop();
  if (tool !== 'sign') use('sign');
  clearTimeout(settling);
  const into = pen.getScreenCTM()!.inverse();
  const place = (e: PointerEvent): Point => {
    const { x, y } = new DOMPoint(e.clientX, e.clientY).matrixTransform(into);
    return [x, y, e.timeStamp];
  };
  const points: Point[] = [place(e)];
  const now = stroke(ink(points));
  pen.append(now);
  line.classList.add('signed', 'writes');
  const move = (e: PointerEvent) => {
    for (const each of e.getCoalescedEvents?.() ?? [e]) {
      const next = place(each), last = points.at(-1)!;
      if (Math.hypot(next[0] - last[0], next[1] - last[1]) > 1.2) points.push(next);
    }
    now.setAttribute('d', ink(points));
  };
  line.setPointerCapture(e.pointerId);
  line.addEventListener('pointermove', move);
  const finish = () => {
    line.removeEventListener('pointermove', move);
    line.removeEventListener('pointerup', finish);
    line.removeEventListener('pointercancel', finish);
    // Whoever signs writes several strokes. After the last one the signature sits down on its line.
    settling = window.setTimeout(() => {
      settling = 0;
      line.classList.add('settles');
      line.classList.remove('writes');
      fit();
    }, 1100);
    change(() => {
      page.typed = '';
      page.signature.push(ink(points));
    });
  };
  line.addEventListener('pointerup', finish);
  line.addEventListener('pointercancel', finish);
});

one('.type').addEventListener('click', () => {
  if (signed()) change(() => ([page.signature, page.typed] = [[], '']));
  else if (page.name.trim()) change(() => (page.typed = page.name.trim()));
  else {
    name.focus();
    one('.tool[data-for=sign] p').textContent = 'Write your name first';
  }
});

all<HTMLButtonElement>('[data-paper-is]').forEach((b) => b.addEventListener('click', () => change(() => (page.paper = b.dataset.paperIs!))));

// Around it

all<HTMLButtonElement>('.dock button').forEach((b) => b.addEventListener('click', () => {
  stop();
  use(b.dataset.tool as Tool);
}));
undo.addEventListener('click', () => go(past, future));
redo.addEventListener('click', () => go(future, past));
one('.back').addEventListener('click', () => {
  stop();
  tall(410);
  device.classList.add('closed');
  device.inert = true;
  file.disabled = false;
  anew.hidden = !past.length && !gone;
  file.focus({ preventScroll: true });
});
/** On a phone, a closed document needs less room than an open one. */
function tall(to?: number) {
  if (innerWidth >= 1000 && !place.style.height) return;
  place.style.height = `${place.offsetHeight}px`;
  void place.offsetHeight;
  place.style.height = `${to ?? device.offsetHeight}px`;
  if (!to) setTimeout(() => (place.style.height = ''), 500);
}
function open() {
  device.classList.remove('closed');
  tall();
  device.inert = false;
  file.disabled = true;
  one<HTMLButtonElement>('.back').focus({ preventScroll: true });
}
file.addEventListener('click', open);
anew.addEventListener('click', () => {
  restart();
  open();
});

// The first highlight draws itself, to show how it's done, unless the visitor is quicker.

let showing = 0;
function stop() {
  clearTimeout(showing);
}
function show(from: number, to: number) {
  if (from > to) return;
  flat()[from].color = 'yellow';
  draw();
  showing = window.setTimeout(show, 70, from + 1, to);
}

device.classList.add('live');
use('mark');
const words = flat().map((w) => w.text);
const first = words.indexOf('something'), last = words.indexOf('eat.');
if (still) flat().slice(first, last + 1).forEach((w) => (w.color = 'yellow')), draw();
else showing = window.setTimeout(show, 1700, first, last);
