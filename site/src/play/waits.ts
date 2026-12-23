/** Things that start once they are in sight. Until the script has run they simply stand there, finished. */
if (!matchMedia('(prefers-reduced-motion: reduce)').matches) {
  const watch = new IntersectionObserver((seen) => {
    for (const { target, isIntersecting } of seen) {
      if (!isIntersecting) continue;
      watch.unobserve(target);
      target.classList.replace('waits', 'runs');
    }
  }, { rootMargin: '0px 0px -20% 0px' });
  for (const thing of document.querySelectorAll('[data-waits]')) {
    if (thing.getBoundingClientRect().top < innerHeight) continue;
    thing.classList.add('waits');
    watch.observe(thing);
  }
}
