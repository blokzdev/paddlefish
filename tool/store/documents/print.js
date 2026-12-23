// Prints the documents seen in the pictures. Everything in them is made up.
//   node tool/store/documents/print.js && python3 tool/store/documents/fields.py
const fs = require('fs'), path = require('path'), { chromium } = require('playwright');
(async () => {
  const browser = await chromium.launch(), page = await browser.newPage({ viewport: { width: 816, height: 1056 } });
  for (const name of ['guide', 'rental', 'recipe', 'signup']) {
    await page.goto('file://' + path.join(__dirname, `${name}.html`));
    await page.pdf({ path: path.join(__dirname, `${name}.pdf`), preferCSSPageSize: true, printBackground: true, outline: true, tagged: true });
  }
  // A printed page has no fields to fill in, so fields.py puts them where the boxes are.
  const boxes = await page.$$eval('[data-field], [data-check]', (all) => all.map((e) => {
    const { left, top, right, bottom } = e.getBoundingClientRect();
    return { name: e.dataset.field ?? e.dataset.check, check: 'check' in e.dataset, box: [left, top, right, bottom].map((n) => n * 0.75) };
  }));
  fs.writeFileSync(path.join(__dirname, '.fields.json'), JSON.stringify(boxes));
  await browser.close();
})();
