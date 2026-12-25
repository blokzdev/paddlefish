/** Scanning, to try. With a mouse the phone moves over the table. With a finger the table slides under the phone.
 * Corners reach for the page that is in sight, and once it stays there the picture is taken. */
type Spot = [x: number, y: number];

const root = document.querySelector<HTMLElement>('.scan .over')!;
const one = <T extends Element = HTMLElement>(what: string) => root.querySelector<T>(what)!;
const table = one('.table'), held = one('.held'), view = one('.view'), shot = one('.shot'), hint = one('.hint'), status = one('[role=status]');
const dim = one('.dim'), corners = one('.corners'), ring = one('.ring');
const pile = one('.pile'), count = one('.count'), pdf = one('.pdf'), typed = one('.typed'), hits = one('.hits'), pages = one('.pages'), again = one('.again');
const papers = [...root.querySelectorAll<HTMLElement>('.paper')], button = (paper: HTMLElement) => paper.querySelector('button')!;
const still = matchMedia('(prefers-reduced-motion: reduce)').matches;
const roomy = matchMedia('(min-width: 900px) and (hover: hover) and (pointer: fine)');
const between = (least: number, value: number, most: number) => Math.max(least, Math.min(most, value));

/** How long a page has to stay in sight, in seconds. */
const hold = 0.7;
let state: 'wait' | 'look' | 'take' | 'read' = 'wait';
let scanned: HTMLElement[] = [];
/** Where the middle of the picture is, and where it is going. */
let x = 0, y = 0, tx = 0, ty = 0;
let quad: Spot[] = [], kept = 0, slid = 0, asked = false;
let inSight = false, begun = false, running = 0, before = 0;

// Where things are, seen from the upper left corner of the table

let wide = 0, high = 0, middle: Spot = [0, 0], rest: Spot[] = [], places: { at: Spot; corners: Spot[] }[] = [];

function measure() {
  root.classList.toggle('moves', roomy.matches);
  [wide, high] = [view.clientWidth, view.clientHeight];
  middle = [held.offsetLeft + held.clientLeft + wide / 2, held.offsetTop + held.clientTop + high / 2];
  const [side, top] = [wide * 0.14, high * 0.2];
  rest = [[side, top], [wide - side, top], [wide - side, high - top], [side, high - top]];
  places = papers.map((paper) => {
    // Its middle stays where it is, whichever way it lies.
    const [w, h] = [paper.offsetWidth / 2, paper.offsetHeight / 2], at: Spot = [paper.offsetLeft + w, paper.offsetTop + h];
    const lies = new DOMMatrix(getComputedStyle(paper).transform);
    return { at, corners: [[-w, -h], [w, -h], [w, h], [-w, h]].map(([x, y]): Spot => {
      const p = lies.transformPoint({ x, y });
      return [at[0] + p.x / p.w, at[1] + p.y / p.w];
    }) };
  });
  if (!quad.length) quad = rest;
  if (state === 'wait' || state === 'read' || !roomy.matches) [x, y] = [tx, ty] = middle;
  put();
  draw(false);
}
function put() {
  held.style.translate = `${(x - middle[0]).toFixed(1)}px ${(y - middle[1]).toFixed(1)}px`;
}
function aim(toX: number, toY: number) {
  const em = wide / 17.2;
  tx = between(wide / 2 + em, toX, root.clientWidth - wide / 2 - em);
  ty = between(middle[1] - 1.5 * em, toY, middle[1] + 4 * em);
}

// The clock. It stands still when nothing moves, and while the phone is out of sight.

function frame(now: number) {
  const time = between(0, (now - before) / 1000, 0.05), was = [x, y, table.scrollLeft - slid];
  before = now;
  slid = table.scrollLeft;
  const near = 1 - Math.exp(-time * 9);
  [x, y] = [x + (tx - x) * near, y + (ty - y) * near];
  put();

  // The page that is closest to the middle, if its middle is in the picture.
  let best = -1, far = Infinity;
  if (state === 'look') places.forEach(({ at }, i) => {
    const [dx, dy] = [at[0] - slid - x, at[1] - y], away = Math.hypot(dx, dy);
    if (!scanned.includes(papers[i]) && Math.abs(dx) < wide / 2 && Math.abs(dy) < high / 2 && away < far) [best, far] = [i, away];
  });
  const seen = best < 0 ? rest : places[best].corners.map(([a, b]): Spot => [a - slid - x + wide / 2, b - y + high / 2]);
  const whole = best >= 0 && seen.every(([a, b]) => a > 0 && b > 0 && a < wide && b < high);
  const speed = Math.hypot(x - was[0], y - was[1], was[2]) / (time || 1);
  kept = whole && speed < 220 ? kept + time : Math.max(0, kept - time * 3);
  let moved = 0;
  quad = quad.map(([a, b], i) => {
    const by = 1 - Math.exp(-time * 13), [da, db] = [between(5, seen[i][0], wide - 5) - a, between(5, seen[i][1], high - 5) - b];
    moved = Math.max(moved, Math.abs(da), Math.abs(db));
    return [a + da * by, b + db * by];
  });
  draw(whole);
  running = 0;
  if (kept >= hold) return take(papers[best]);
  if (moved > 0.4 || kept || whole || Math.abs(tx - x) > 0.3 || Math.abs(ty - y) > 0.3) wake(now);
}
function wake(from = performance.now()) {
  if (running || !inSight) return;
  before = from;
  running = requestAnimationFrame(frame);
}
function draw(whole: boolean) {
  const at = ([x, y]: Spot) => `${x.toFixed(1)} ${y.toFixed(1)}`;
  dim.setAttribute('d', `M0 0H${wide}V${high}H0ZM${quad.map(at).join('L')}Z`);
  corners.setAttribute('d', quad.map((p, i) => {
    const arm = (q: Spot) => { const part = Math.min(0.3, 24 / (Math.hypot(q[0] - p[0], q[1] - p[1]) || 1)); return at([p[0] + (q[0] - p[0]) * part, p[1] + (q[1] - p[1]) * part]); };
    return `M${arm(quad[(i + 3) % 4])}L${at(p)}L${arm(quad[(i + 1) % 4])}`;
  }).join(''));
  ring.style.setProperty('--ring', `${Math.min(1, kept / hold)}`);
  const says = state === 'take' || state === 'read' ? '' : whole ? 'Hold still' : `${roomy.matches ? 'Move' : 'Slide'} to ${scanned.length ? 'the next' : 'a'} page`;
  if (hint.textContent !== says) hint.textContent = says;
}

// Taking a picture

const sleep = (long: number) => new Promise((done) => setTimeout(done, still ? 0 : long));
function copy(paper: HTMLElement) {
  const page = document.createElement('div');
  page.className = `paper ${paper.dataset.name}`;
  page.append(paper.firstElementChild!.cloneNode(true));
  return page;
}
async function take(paper: HTMLElement) {
  const { at } = places[papers.indexOf(paper)], page = copy(paper), name = paper.dataset.name!;
  state = 'take';
  kept = 0;
  scanned.push(paper);
  paper.classList.add('done');
  button(paper).ariaLabel = `The ${name} is scanned`;
  button(paper).ariaDisabled = 'true';
  if (!still) {
    shot.replaceChildren(page);
    shot.classList.add('on');
    one('.flash').animate([{ opacity: 0.9 }, { opacity: 0 }], { duration: 380, easing: 'ease-out' });
    const lies = (x: number, y: number, lie: string, turn: string, scale: number) => ({ transform: `translate(${x}px, ${y}px) perspective(60em) rotateX(${lie}) rotate(${turn}) scale(${scale})` });
    const own = getComputedStyle(paper), fit = Math.min((wide - 30) / paper.offsetWidth, (high - 60) / paper.offsetHeight);
    const flat = lies(0, 0, '0deg', '0deg', fit);
    await page.animate([lies(at[0] - slid - x, at[1] - y, own.getPropertyValue('--lie'), own.getPropertyValue('--turn'), 1), flat], { duration: 560, easing: 'cubic-bezier(.22, 1, .3, 1)', fill: 'forwards' }).finished;
    await sleep(380);
    shot.classList.remove('on');
    const [left, down] = [pile.offsetLeft + pile.offsetWidth / 2 - wide / 2, high / 2 + pile.offsetTop + pile.offsetHeight / 2];
    await page.animate([flat, lies(left, down, '0deg', '0deg', pile.offsetHeight / paper.offsetHeight)], { duration: 420, easing: 'cubic-bezier(.5, 0, .3, 1)', fill: 'forwards' }).finished;
    shot.replaceChildren();
  }
  pile.append(document.createElement('span'));
  const many = scanned.length;
  count.textContent = many === 1 ? '1 page' : `${many} pages`;
  // What it did by itself isn't read out.
  if (asked) status.textContent = `The ${name} is scanned. ${count.textContent}.`;
  if (many === papers.length) return read();
  state = 'look';
  wake();
}

/** The pages are one PDF, and a word is found in it. */
async function read() {
  state = 'read';
  root.classList.remove('holding');
  hint.textContent = typed.textContent = hits.textContent = '';
  pages.classList.remove('found');
  pages.style.transform = '';
  pages.replaceChildren(...scanned.map(copy));
  pdf.hidden = false;
  [tx, ty] = middle;
  if (still) [x, y] = middle;
  wake();
  await sleep(800);
  for (const letter of 'butter') {
    if (state !== 'read') return;
    typed.textContent += letter;
    await sleep(110);
  }
  await sleep(200);
  if (state !== 'read') return;
  const found = pages.querySelector<HTMLElement>('.recipe')!, room = pdf.clientHeight - pages.offsetTop;
  pages.style.transform = `translateY(${-between(0, found.offsetTop + found.offsetHeight / 2 - room * 0.42, Math.max(0, pages.offsetHeight - room))}px)`;
  pages.classList.add('found');
  hits.textContent = '1 of 2';
  status.textContent = 'The 3 pages are one PDF. A search finds the word butter twice, in the recipe.';
}

again.addEventListener('click', (e) => {
  state = 'wait';
  scanned = [];
  pdf.hidden = true;
  pile.replaceChildren();
  count.textContent = status.textContent = '';
  for (const paper of papers) {
    paper.classList.remove('done');
    button(paper).ariaLabel = `Scan the ${paper.dataset.name}`;
    button(paper).ariaDisabled = null;
  }
  if (!e.detail) button(papers[0]).focus({ preventScroll: true });
  // The one in the middle waits until somebody moves.
  if (roomy.matches) return void draw(false);
  table.classList.remove('snaps');
  table.scrollTo({ left: 0, behavior: still ? 'instant' : 'smooth' });
  state = 'look';
  wake();
});

// Moving the phone, or the table

function go(paper: HTMLElement) {
  if (state === 'read' || scanned.includes(paper)) return;
  if (state === 'wait') state = 'look';
  const { at } = places[papers.indexOf(paper)];
  table.classList.add('snaps');
  if (roomy.matches) aim(...at);
  else table.scrollTo({ left: at[0] - middle[0], behavior: still ? 'instant' : 'smooth' });
  if (still && state === 'look') {
    [x, y] = [tx, ty];
    put();
    return void take(paper);
  }
  wake();
}
for (const paper of papers) {
  button(paper).disabled = false;
  button(paper).addEventListener('click', () => {
    asked = true;
    go(paper);
  });
}
root.addEventListener('pointermove', (e) => {
  // When the page scrolls under a mouse at rest, that isn't someone holding the phone.
  if (!roomy.matches || still || state === 'read' || e.pointerType !== 'mouse' || !(e.movementX || e.movementY)) return;
  const { left, top } = root.getBoundingClientRect();
  asked = begun = true;
  if (state === 'wait') state = 'look';
  root.classList.add('holding');
  aim(e.clientX - left, e.clientY - top);
  wake();
});
root.addEventListener('pointerleave', () => root.classList.remove('holding'));
table.addEventListener('scroll', () => wake(), { passive: true });
table.addEventListener('pointerdown', () => {
  asked = begun = true;
  if (state === 'wait') state = 'look';
  table.classList.add('snaps');
});

measure();
new ResizeObserver(measure).observe(root);
roomy.addEventListener('change', measure);
// The first page is scanned without anyone asking, once, so that it is plain what this is.
new IntersectionObserver(([{ isIntersecting, intersectionRatio }]) => {
  inSight = isIntersecting;
  if (inSight) wake();
  if (intersectionRatio < 0.5 || begun) return;
  begun = true;
  setTimeout(() => state === 'wait' && !asked && go(papers[0]), still ? 0 : 500);
}, { threshold: [0, 0.5] }).observe(held);
