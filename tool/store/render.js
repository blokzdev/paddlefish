// Makes the pictures in store/, sorted the way Google Play asks for them, from real screens. First take those:
//   SHOTS=1 SCALE=3 flutter test tool/store/scenes_test.dart
//   SHOTS=1 SCALE=2 flutter test tool/store/play_test.dart
//   node tool/store/render.js
const { chromium } = require('playwright'); const fs = require('fs'); const path = require('path');
const root = path.join(__dirname, '..', '..'), out = path.join(root, 'store');
const data = (file, type) => `data:${type};base64,${fs.readFileSync(path.join(root, file)).toString('base64')}`;
const screen = (name) => data(`build/shots/store_${name}.png`, 'image/png');
const mark = fs.readFileSync(path.join(root, 'tool/brand/mark.svg'), 'utf8');
const style = `
@font-face { font-family: Head; src: url(${data('assets/fonts/BricolageGrotesque-Bold.ttf', 'font/ttf')}) }
@font-face { font-family: Body; src: url(${data('assets/fonts/InstrumentSans-Medium.ttf', 'font/ttf')}) }
* { margin: 0; box-sizing: border-box }
body { overflow: hidden; font-family: Body; color: #0B2B30; background: #DCE8E8 }
body.dark { color: #fff; background: #0A4650 }
h1 { font-family: Head; letter-spacing: -0.02em; line-height: 1.04 }
img { display: block }
`;
const phones = [
  ['phone/1-read', 'read', 'Tap a PDF<br>and it opens', 'And next time, right where you left off'],
  ['phone/2-edit', 'edit', 'Fix a word,<br>right on the page', 'Paragraphs flow on, tables stay in line'],
  ['phone/3-sign', 'sign', 'Sign it<br>right there', 'Draw it, type it, or lift it off a photo'],
  ['phone/4-mark', 'mark', 'Think out loud<br>in the margins', 'Highlight, draw and comment'],
  ['phone/5-redact', 'redact', 'Redacted<br>means gone', 'Deleted from the file, and checked'],
  ['phone/6-private', 'home', 'Yours, and<br>nobody else’s', 'Everything happens on your phone', 'dark'],
];
const desktops = [
  ['desktop/1-read', 'desktop_read', 'Reading, with everything at hand'],
  ['desktop/2-edit', 'desktop_edit', 'Click a paragraph and type'],
  ['desktop/3-fill', 'desktop_fill', 'Forms that know what they ask for'],
];

(async () => {
  const b = await chromium.launch(), p = await b.newPage();
  const shot = async (file, width, height, html, dark) => {
    fs.mkdirSync(path.dirname(path.join(out, file)), { recursive: true });
    await p.setViewportSize({ width, height });
    await p.setContent(`<style>${style}</style><body class="${dark ? 'dark' : ''}">${html}</body>`);
    await p.evaluate(() => document.fonts.ready);
    await p.screenshot({ path: path.join(out, file), type: file.endsWith('jpg') ? 'jpeg' : 'png', ...(file.endsWith('jpg') && { quality: 90 }) });
  };
  for (const [file, name, title, line, dark] of phones) {
    await shot(`${file}.jpg`, 1080, 1920, `
      <div style="padding: 110px 90px 0"><h1 style="font-size: 106px">${title}</h1>
      <p style="font-size: 42px; margin-top: 30px; opacity: .8">${line}</p></div>
      <div style="position: absolute; left: 130px; top: 540px; width: 820px; border: 14px solid #10191B; border-radius: 84px;
        overflow: hidden; box-shadow: 0 40px 90px #0a465055"><img src="${screen(name)}" width="792"></div>`, dark);
  }
  for (const [file, name, title] of desktops) {
    await shot(`${file}.jpg`, 1920, 1080, `
      <h1 style="font-size: 68px; text-align: center; padding-top: 56px">${title}</h1>
      <div style="position: absolute; left: 240px; top: 182px; width: 1440px; border-radius: 18px; overflow: hidden;
        box-shadow: 0 30px 80px #0a465055"><img src="${screen(name)}" width="1440"></div>`);
  }
  // On larger screens Google wants the app alone, without words around it.
  for (const device of ['tablet-7', 'tablet-10', 'foldable']) {
    fs.rmSync(path.join(out, device), { recursive: true, force: true });
    for (const file of fs.readdirSync(path.join(root, 'build/shots')).filter((f) => f.startsWith(`store_${device}-`))) {
      const name = path.parse(file).name.slice(`store_${device}-`.length);
      // A PNG says its size in its first bytes.
      const head = fs.readFileSync(path.join(root, 'build/shots', file)), width = head.readUInt32BE(16), height = head.readUInt32BE(20);
      await shot(`${device}/${name}.jpg`, width, height, `<img src="${screen(`${device}-${name}`)}">`);
    }
  }
  // The banner. Google cuts a little off its edges at times, and wants no picture of a phone in it.
  await shot('feature.png', 1024, 500, `
    <div style="position: absolute; left: 76px; top: 118px; width: 520px">
      <div style="width: 96px; margin-left: -8px">${mark}</div>
      <h1 style="font-size: 76px; margin-top: 8px">Paddlefish</h1>
      <p style="font-size: 27px; margin-top: 14px; line-height: 1.35">Read, sign, edit, scan and redact PDFs,<br>right on your own device.</p></div>
    <div style="position: absolute; left: 640px; top: 74px; width: 330px; height: 470px; background: #C9DCDC; border-radius: 8px; transform: rotate(-4deg)"></div>
    <div style="position: absolute; left: 640px; top: 66px; width: 330px; height: 470px; border-radius: 8px; overflow: hidden;
      transform: rotate(5deg); box-shadow: 0 30px 60px #0008"><img src="${screen('tablet-7-3-mark')}" width="420"
      style="margin: -106px 0 0 -45px"></div>`, true);
  await b.close();
})();
