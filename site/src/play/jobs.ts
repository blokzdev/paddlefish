/** The phone shows the job that is being read, or that the mouse or the keyboard is on. */
const jobs = [...document.querySelectorAll('.job')];
const show = (now: Element) => jobs.forEach((job) => job.classList.toggle('now', job === now));
const reading = new IntersectionObserver((seen) => {
  const one = seen.find((s) => s.isIntersecting);
  if (one) show(one.target.closest('.job')!);
}, { rootMargin: '-48% 0px -51% 0px' });

for (const job of jobs) {
  const text = job.querySelector('.text')!;
  reading.observe(text);
  text.addEventListener('pointerenter', () => show(job));
  text.addEventListener('focusin', () => show(job));
}
