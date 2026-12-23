/** What this page asked for, counted by the browser, and the signature from the first view. */
const slip = document.querySelector<HTMLElement>('.slip')!;
const put = (where: string, what: string) => (slip.querySelector(where)!.textContent = what);

function count() {
  const asked = [...performance.getEntriesByType('navigation'), ...performance.getEntriesByType('resource')] as PerformanceResourceTiming[];
  const ours = asked.filter((one) => new URL(one.name).origin === location.origin);
  const size = Math.round(ours.reduce((sum, one) => sum + one.encodedBodySize, 0) / 1024);
  put('.ours', `${ours.length} files, ${size} KB`);
  put('.others', `${asked.length - ours.length}`);
  // The rules of this site let none of its pages ask anyone else.
  put('.count', `Your browser counted these just now.${asked.length > ours.length ? ' One of its extensions must have added something.' : ''}`);
}

document.addEventListener('signed', (e) => {
  const { strokes, typed } = (e as CustomEvent<{ strokes: string[]; typed: string }>).detail;
  slip.querySelector('.ink svg')!.replaceChildren(...strokes.map((d) => {
    const path = document.createElementNS('http://www.w3.org/2000/svg', 'path');
    path.setAttribute('d', d);
    return path;
  }));
  put('.typed', typed);
  slip.classList.toggle('has', strokes.length > 0 || typed !== '');
});

slip.hidden = false;
new IntersectionObserver((seen) => seen.some((s) => s.isIntersecting) && count()).observe(slip);
