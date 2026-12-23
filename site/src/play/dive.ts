/** Where the page is under water, so is the bar at the top. */
const bar = document.querySelector('header')!, deep = new Set<Element>();
const watch = new IntersectionObserver((seen) => {
  for (const { target, isIntersecting } of seen) isIntersecting ? deep.add(target) : deep.delete(target);
  bar.classList.toggle('under', deep.size > 0);
}, { rootMargin: '-40px 0px -90% 0px' });
document.querySelectorAll('[data-deep]').forEach((part) => watch.observe(part));
