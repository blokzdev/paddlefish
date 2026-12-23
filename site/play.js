// Uses everything there is to use on the first page, by mouse or finger and by keyboard. check.js runs it.

/** @param {import('playwright-core').Page} page */
export async function play(page, say, { touch, moves }) {
  const need = (fine, what) => fine || say(what);
  const all = (where, how) => page.locator(where).evaluateAll(how);
  const press = (what) => (touch ? what.tap() : what.click());
  const device = page.locator('.device'), word = (text) => device.locator('.word', { hasText: text }).first();
  const tool = (name) => press(device.locator('.dock').getByText(name, { exact: true }));
  const has = async (what, name) => (await what.getAttribute('class')).split(' ').includes(name);
  const undo = device.getByRole('button', { name: 'Undo' }), redo = device.getByRole('button', { name: 'Redo' });
  const drag = async (from, to, steps = 6) => {
    const at = async (what) => { const b = await what.boundingBox(); return [b.x + b.width / 2, b.y + b.height / 2]; };
    await from.scrollIntoViewIfNeeded();
    await page.mouse.move(...(await at(from)));
    await page.mouse.down();
    await page.mouse.move(...(typeof to === 'function' ? to(await at(from)) : await at(to)), { steps });
    await page.mouse.up();
  };

  // The file has opened, and shows by itself how to highlight.
  await device.locator('.word.lit.last').waitFor();
  await press(word('hat'));
  need(await has(word('hat'), 'lit'), "doesn't highlight a word");
  await press(undo);
  need(!(await has(word('hat'), 'lit')), "doesn't undo");
  await press(redo);
  need(await has(word('hat'), 'lit'), "doesn't redo");
  await press(device.getByRole('button', { name: 'Highlight in green' }));
  await drag(word('float'), word('morning'));
  need((await device.locator('.word.green').count()) === 3, "doesn't highlight three words in one go");
  await device.locator('.sheet').focus();
  await page.keyboard.press('Home');
  await page.keyboard.press('Space');
  need((await device.getByRole('status').textContent()) === 'We, highlighted', "can't be highlighted by keyboard");

  await tool('Fill & sign');
  await device.getByLabel('Name').fill('Robin Vale');
  await device.getByLabel('Paddle').check();
  await press(device.getByRole('button', { name: 'Type it' }));
  need((await device.locator('.typed').textContent()) === 'Robin Vale', "doesn't sign with a name");
  need((await page.locator('.slip .typed').textContent()) === 'Robin Vale', "doesn't show the name further down");
  await press(device.getByRole('button', { name: 'Clear' }));
  await drag(device.locator('.line'), ([x, y]) => [x + 70, y - 12]);
  need((await all('.device .line path, .slip .ink path', (p) => p.length)) === 2, "doesn't show a drawn signature in both places");

  await tool('Edit');
  await (touch ? word('sokcs').tap() : word('sokcs').click());
  await word('sokcs').evaluate((w) => getSelection().selectAllChildren(w));
  await page.keyboard.type('socks,');
  await device.getByText('Fixed, and the lines moved along').waitFor();
  await press(undo);
  need((await word('sokcs').count()) === 1, "doesn't undo typing");

  await tool('Redact');
  await press(device.getByRole('button', { name: 'Find' }));
  need((await device.locator('.places').textContent()) === '2 places marked', "doesn't find the phone number and the address");
  await press(device.locator('.cut'));
  need(!/555-0132|example\.com/.test(await device.evaluate((d) => d.innerHTML)), 'keeps words that were redacted');
  need((await undo.isDisabled()) && (await redo.isDisabled()), 'could bring redacted words back');

  await tool('View');
  await press(device.getByRole('button', { name: 'Night paper' }));
  need((await device.locator('.sheet').getAttribute('data-paper')) === 'night', "doesn't change the paper");
  await press(device.getByRole('button', { name: 'Close the document' }));
  await press(page.getByRole('button', { name: 'Open River trip.pdf' }));
  await device.getByText('maya.lindqvist@example.com').waitFor();
  if (!touch) {
    const width = () => device.evaluate((d) => d.offsetWidth), before = await width();
    await page.getByText('Android', { exact: true }).first().click();
    await page.waitForTimeout(700);
    need((await width()) < before - 100, "doesn't turn into a phone");
  }

  // Boxes to pull off.
  const strips = page.locator('.strip:not([inert])');
  await drag(strips.first(), ([x, y]) => [x + 60, y + 50]);
  need((await strips.count()) === 2, "doesn't let a box be pulled off");
  for (let left = 2; left; left--) {
    await strips.first().focus();
    await page.keyboard.press('Enter');
  }
  need((await strips.count()) === 0, "doesn't let boxes be taken off by keyboard");
  need(await page.getByRole('button', { name: 'Put the boxes back' }).evaluate((b) => b === document.activeElement), 'loses the keyboard after the last box');
  await page.keyboard.press('Enter');
  need((await strips.count()) === 3, "doesn't put the boxes back");

  await page.locator('.slip').scrollIntoViewIfNeeded();
  await page.waitForFunction(() => document.querySelector('.others').textContent !== '');
  need((await page.locator('.others').textContent()) === '0', 'has asked another company for something');
  need(/^\d+ files, \d+ KB$/.test(await page.locator('.ours').textContent()), "doesn't count its own files");

  await page.locator('.bill .total').evaluate((e) => e.scrollIntoView({ block: 'center', behavior: 'instant' }));
  await page.waitForFunction(() => getComputedStyle(document.querySelector('.stamp')).opacity === '1' && !document.querySelector('.waits .paper'));

  for (const job of await page.locator('.job').all()) {
    await job.locator('.text').evaluate((e) => e.scrollIntoView({ block: 'center', inline: 'center', behavior: 'instant' }));
    await page.waitForTimeout(80);
    const name = await job.locator('h3').textContent();
    if (!touch) need(await has(job, 'now'), `doesn't show the screen for "${name}"`);
    need(await job.locator('img').evaluate((i) => i.decode().then(() => i.naturalWidth > 0, () => false)), `has no picture for "${name}"`);
  }

  // The sheet folds on the way down, and is a fish at the end.
  const shape = () => page.locator('.folding .paper').first().getAttribute('d');
  const before = await shape();
  await page.evaluate(() => scrollTo({ top: document.body.scrollHeight, behavior: 'instant' }));
  await page.waitForTimeout(150);
  need((await shape()).startsWith('M226 0C96 28'), "doesn't end as a fish");
  if (moves) need(before !== (await shape()), "doesn't fold");
}

/** Without scripts it is all there to read, and nothing asks for a click it can't answer. */
export async function read(page, say) {
  for (const text of ['Open the PDF, fix it, sign it, done', 'maya.lindqvist@example.com', 'Paddlefish takes them out of the file', 'Nothing due', 'Scroll through it']) {
    if (!(await page.getByText(text).first().isVisible())) say(`doesn't show "${text}"`);
  }
  for (const useless of ['.device button', '.slip', '.again', '.file']) {
    if (await page.locator(useless).first().isVisible()) say(`shows ${useless}, which does nothing`);
  }
}
