// The picture that shows when someone shares a link to the website, and the icon for a phone's home screen.
// Run after pictures.sh: node tool/site/card.js
const { chromium } = require('playwright'), fs = require('fs'), path = require('path');
const root = path.join(__dirname, '../..'), data = (file, type) => `data:${type};base64,${fs.readFileSync(path.join(root, file)).toString('base64')}`;
const mark = fs.readFileSync(path.join(root, 'tool/brand/mark.svg'), 'utf8').replace(/<\/?svg[^>]*>/g, '');
const svg = `<svg viewBox="66 66 380 380">${mark}</svg>`;
const font = (name, file, weight) => `@font-face{font-family:${name};font-weight:${weight};src:url(${data(`assets/fonts/${file}.ttf`, 'font/ttf')})}`;
const card = `<style>${font('B', 'BricolageGrotesque-Bold', 700)}${font('I', 'InstrumentSans-Medium', 500)}
*{margin:0;box-sizing:border-box}body{width:1200px;height:630px;overflow:hidden;background:#0b5561;color:#fff;position:relative;font-family:I}
.waves{position:absolute;left:0;bottom:0;width:1200px;height:200px}
.words{position:absolute;left:76px;top:78px;width:640px}.name{display:flex;align-items:center;gap:18px;font:700 40px/1 B;letter-spacing:-.02em}.name svg{width:70px;height:70px;overflow:visible}
h1{font:700 86px/.99 B;letter-spacing:-.025em;margin:46px 0 26px}p{font-size:33px;line-height:1.35;color:#dcebed}
.phone{position:absolute;right:88px;top:62px;width:330px;border:11px solid #0c1719;border-radius:52px;overflow:hidden;background:#0c1719;transform:rotate(4deg)}.phone img{display:block;width:100%;border-radius:41px}</style>
<svg class="waves" viewBox="0 0 1600 220" preserveAspectRatio="none"><path fill="#0f6674" d="M0 96 Q240 20 520 84 T1060 70 T1600 44 V220 H0Z"/><path fill="#137988" d="M0 150 Q320 94 640 144 T1200 130 T1600 114 V220 H0Z"/></svg>
<div class="words"><div class="name">${svg}Paddlefish</div><h1>The PDF app that leaves you alone</h1><p>Read, fill in, sign and edit PDFs.<br>Free for Windows and Android.</p></div>
<div class="phone"><img src="${data('site/src/pictures/phone-read-light.webp', 'image/webp')}"></div>`;
const touch = `<style>*{margin:0}body{width:180px;height:180px;background:#0b5561;display:grid;place-items:center}svg{width:128px;height:128px}</style>${svg}`;
(async () => {
  const browser = await chromium.launch();
  for (const [html, width, height, name] of [[card, 1200, 630, 'card'], [touch, 180, 180, 'touch']]) {
    const page = await browser.newPage({ viewport: { width, height } });
    await page.setContent(html, { waitUntil: 'load' });
    await page.evaluate(() => document.fonts.ready);
    await page.screenshot({ path: path.join(root, `site/public/${name}.png`) });
  }
  await browser.close();
})();
