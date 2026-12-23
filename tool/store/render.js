// Puts words around real screens for the stores and the readme. First take the screens:
//   SHOTS=1 SCALE=3 flutter test tool/store/scenes_test.dart && node tool/store/render.js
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
  ['1-read', 'read', 'Tap a PDF<br>and it opens', 'No sign-up, no ads, nothing in the way'],
  ['2-edit', 'edit', 'Fix a word,<br>right on the page', 'Paragraphs flow on, tables stay in line'],
  ['3-sign', 'sign', 'Sign it<br>right there', 'Draw it, type it, or lift it off a photo'],
  ['4-mark', 'mark', 'Think out loud<br>in the margins', 'Highlight, draw and comment'],
  ['5-redact', 'redact', 'Redacted<br>means gone', 'Deleted from the file, and checked'],
  ['6-private', 'home', 'Yours, and<br>nobody else’s', 'No account. No tracking. No cloud', 'dark'],
];
const desktops = [
  ['desktop-1-read', 'desktop_read', 'Reading, with everything at hand'],
  ['desktop-2-edit', 'desktop_edit', 'Click a paragraph and type'],
  ['desktop-3-fill', 'desktop_fill', 'Forms that know what they ask for'],
];

(async () => {
  const b = await chromium.launch(), p = await b.newPage();
  fs.mkdirSync(out, { recursive: true });
  const shot = async (file, width, height, html, dark) => {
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
  // Google asks for this one, and cuts a little off its edges at times.
  await shot('feature.png', 1024, 500, `
    <div style="position: absolute; left: 76px; top: 118px; width: 520px">
      <div style="width: 96px; margin-left: -8px">${mark}</div>
      <h1 style="font-size: 76px; margin-top: 8px">Paddlefish</h1>
      <p style="font-size: 27px; margin-top: 14px; line-height: 1.35">Read, sign, edit, scan and redact PDFs.<br>Free, and only on your device.</p></div>
    <div style="position: absolute; left: 690px; top: 66px; width: 250px; border: 6px solid #10191B; border-radius: 34px;
      overflow: hidden; transform: rotate(5deg); box-shadow: 0 30px 60px #0008"><img src="${screen('mark')}" width="238"></div>`, true);
  await b.close();
})();
