/** Light or dark: like the system, unless someone chose in the menu, or pressed the sun. It spreads from there. */
type Sky = 'system' | 'light' | 'dark';
const root = document.documentElement, system = matchMedia('(prefers-color-scheme: dark)');
const still = matchMedia('(prefers-reduced-motion: reduce)');
const menu = document.querySelector<HTMLElement>('#sky')!, opener = document.querySelector<HTMLElement>('.sky')!;
const sun = document.querySelector<HTMLButtonElement>('button.sun');
// Pictures come in both. The browser picks by the system, so they have to be told.
const parts = [...document.querySelectorAll<HTMLSourceElement | HTMLMetaElement>(':is(source, meta)[media*=color-scheme]')].map((part) => ({ part, night: part.media.includes('dark') }));

const chosen = () => (root.dataset.sky ?? 'system') as Sky;
const dark = () => (chosen() === 'system' ? system.matches : chosen() === 'dark');
function show() {
  for (const { part, night } of parts) part.media = night === dark() ? 'all' : 'not all';
  for (const one of menu.querySelectorAll('button')) one.ariaPressed = `${one.dataset.sky === chosen()}`;
  if (sun) sun.ariaLabel = dark() ? 'Turn the moon into the sun' : 'Turn the sun into the moon';
}
function choose(to: Sky) {
  if (to === 'system') delete root.dataset.sky;
  else root.dataset.sky = to;
  try {
    to === 'system' ? localStorage.removeItem('sky') : localStorage.setItem('sky', to);
  } catch {} // Without storage it holds for this page.
  show();
}

/** The new light spreads from where it was asked for. */
function spread(from: HTMLElement, to: Sky) {
  const change = () => {
    menu.hidePopover();
    choose(to);
  };
  if (still.matches || !document.startViewTransition || (to === 'system' ? system.matches : to === 'dark') === dark()) return change();
  const box = from.getBoundingClientRect(), [x, y] = [box.left + box.width / 2, box.top + box.height / 2];
  const far = Math.hypot(Math.max(x, innerWidth - x), Math.max(y, innerHeight - y));
  root.classList.add('turning');
  const turn = document.startViewTransition(change);
  turn.ready.then(() => root.animate(
    { clipPath: [`circle(${box.width / 2}px at ${x}px ${y}px)`, `circle(${far}px at ${x}px ${y}px)`] },
    { duration: 650, easing: 'cubic-bezier(.4, 0, .2, 1)', pseudoElement: '::view-transition-new(root)' },
  ), () => {}); // Skipped, for example in a hidden tab: then it has simply changed.
  turn.finished.finally(() => root.classList.remove('turning'));
}

for (const one of menu.querySelectorAll('button')) one.addEventListener('click', () => spread(opener, one.dataset.sky as Sky));
menu.addEventListener('beforetoggle', () => {
  const box = opener.getBoundingClientRect();
  menu.style.top = `${box.bottom + 8}px`;
  menu.style.right = `${Math.max(12, root.clientWidth - box.right - 40)}px`;
});
addEventListener('scroll', () => menu.matches(':popover-open') && menu.hidePopover(), { passive: true });
sun?.addEventListener('click', () => {
  const to = dark() ? 'light' : 'dark';
  // Back where the system is, it follows the system again.
  spread(sun, (to === 'dark') === system.matches ? 'system' : to);
});
if (sun) sun.disabled = false;
system.addEventListener('change', show);
show();
