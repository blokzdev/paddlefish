// Light or dark, if someone chose. It runs before the page is drawn, and the choice never leaves the browser.
try {
  const sky = localStorage.getItem('sky');
  if (sky) document.documentElement.dataset.sky = sky;
} catch {}
