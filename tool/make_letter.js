// Prints letter.html with Chromium, so the tests have a page made the way most web apps make them.
//   node tool/make_letter.js <photo.jpg>
const fs = require('fs'), path = require('path'), { chromium } = require('playwright');
(async () => {
  const photo = 'data:image/jpeg;base64,' + fs.readFileSync(process.argv[2]).toString('base64');
  const work = path.join(__dirname, '.letter.html');
  fs.writeFileSync(work, fs.readFileSync(path.join(__dirname, 'letter.html'), 'utf8').replaceAll('PHOTO', photo));
  const browser = await chromium.launch(), page = await browser.newPage();
  await page.goto('file://' + work);
  await page.pdf({ path: path.join(__dirname, '../test/fixtures/letter.pdf'), preferCSSPageSize: true, printBackground: true });
  await browser.close();
  fs.unlinkSync(work);
})();
