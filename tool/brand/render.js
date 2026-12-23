// Renders the app icon at every size, in light and dark. Run: node tool/brand/render.js
const { chromium } = require('playwright'); const fs = require('fs'); const path = require('path');
const root = path.join(__dirname, '..', '..');
const dark = fs.readFileSync(path.join(__dirname, 'mark.svg'), 'utf8').replace(/<\/?svg[^>]*>/g, '');
const light = dark.replace('fill="#FFFFFF" stroke="#FFFFFF"', 'fill="#0F6674" stroke="#0F6674"');
// Android tints the single-colour version itself; the fold survives as a lighter half.
const mono = dark.replace('fill="url(#belly)" stroke="url(#belly)"', 'fill="#fff" stroke="#fff" opacity="0.55"');
const paint = (a, b) => `<linearGradient id="bg" x1="0" y1="0" x2="0" y2="1"><stop offset="0" stop-color="${a}"/><stop offset="1" stop-color="${b}"/></linearGradient>`;
const night = paint('#147686', '#0A4650'), day = paint('#FFFFFF', '#E3EDEE');
const svg = (mark, scale, bg = '') => `<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 512 512" width="100%" height="100%">${bg}
<g transform="translate(256 256) scale(${scale}) translate(-256 -256)">${mark}</g></svg>`;
const square = '<rect width="512" height="512" fill="url(#bg)"/>', circle = '<circle cx="256" cy="256" r="248" fill="url(#bg)"/>';
const rounded = '<rect x="16" y="16" width="480" height="480" rx="112" fill="url(#bg)"/>';

(async () => {
  const b = await chromium.launch(); const p = await b.newPage();
  const shot = async (art, size, file) => {
    await p.setViewportSize({ width: size, height: size });
    await p.setContent(`<style>*{margin:0}body{width:${size}px;height:${size}px;overflow:hidden}svg{display:block}</style>${art}`);
    fs.mkdirSync(path.dirname(path.join(root, file)), { recursive: true });
    await p.screenshot({ path: path.join(root, file), omitBackground: true });
  };
  const res = 'android/app/src/main/res';
  for (const [d, k] of Object.entries({ mdpi: 1, hdpi: 1.5, xhdpi: 2, xxhdpi: 3, xxxhdpi: 4 })) {
    for (const [q, mark, bg] of [['', light, day], ['-night', dark, night]]) {
      await shot(svg(mark, 0.84, bg + rounded), 48 * k, `${res}/mipmap${q}-${d}/ic_launcher.png`);
      await shot(svg(mark, 0.76, bg + circle), 48 * k, `${res}/mipmap${q}-${d}/ic_launcher_round.png`);
      await shot(svg(mark, 0.6), 108 * k, `${res}/mipmap${q}-${d}/ic_launcher_foreground.png`);
    }
    await shot(svg(mono, 0.6), 108 * k, `${res}/mipmap-${d}/ic_launcher_mono.png`);
  }
  await shot(svg(dark, 0.84, night + square), 512, 'assets/brand/store_icon.png');
  await shot(svg(light, 0.84, day + square), 512, 'assets/brand/store_icon_light.png');
  // Beside the installer's last page. It is shown at 164 × 314, and up to 2.5 times that.
  await p.setViewportSize({ width: 410, height: 785 });
  await p.setContent(`<style>*{margin:0}body{width:410px;height:785px;overflow:hidden}svg{display:block}</style>
    <svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 410 785"><rect width="410" height="785" fill="url(#bg)"/>${night}
    <g transform="translate(205 392) scale(0.68) translate(-256 -256)">${dark}</g></svg>`);
  await p.screenshot({ path: path.join(root, 'tool/windows/side.png') });
  for (const s of [16, 24, 32, 48, 64, 128, 256]) await shot(svg(dark, 0.88, night + rounded), s, `build/icon/${s}.png`);
  await b.close();
})();
