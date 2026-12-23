// Uses everything there is to use on the first page, by mouse or finger and by keyboard. check.js runs it.

/** @param {import('playwright-core').Page} page */
export async function play(page, say, { touch, moves, audit }) {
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
  await press(device.getByRole('button', { name: 'Clear' }));
  // Two strokes, far larger than the line, and the second starts above it. They sit down on the line by themselves.
  await drag(device.locator('.line'), ([x, y]) => [x + 90, y - 150]);
  await drag(device.locator('.line'), ([x, y]) => [x - 80, y + 90]);
  need((await all('.device .line path', (p) => p.length)) === 2, "doesn't show a drawn signature");
  await page.waitForFunction(() => {
    const line = document.querySelector('.line').getBoundingClientRect(), name = document.querySelector('.line g').getBoundingClientRect();
    return name.height > 20 && name.top >= line.top - 1 && name.bottom <= line.bottom + 1 && name.left >= line.left - 1 && name.right <= line.right + 1;
  }).catch(() => say("doesn't fit a large signature to its line"));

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
  // Closed, it can be opened again as it was, or as a clean one.
  const close = device.getByRole('button', { name: 'Close the document' });
  await press(close);
  await press(page.getByText('Open it again'));
  need((await device.locator('.sheet').getAttribute('data-paper')) === 'night', 'forgets what was done when the document is closed');
  await page.waitForTimeout(moves ? 600 : 50);
  await press(close);
  await press(page.getByRole('button', { name: 'Start over with a clean one' }));
  await device.getByText('maya.lindqvist@example.com').waitFor();
  if (!touch) {
    const width = () => device.evaluate((d) => d.offsetWidth), before = await width();
    await page.getByText('On a phone', { exact: true }).click();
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

  // Below the surface the bar at the top is dark as well.
  await page.locator('#private').evaluate((e) => e.scrollIntoView({ block: 'start', behavior: 'instant' }));
  await page.waitForTimeout(300);
  need(await has(page.locator('header'), 'under').catch(() => false), "doesn't take the bar under water");
  await audit?.('under water: ');

  // The document in the phone can be pulled out, and goes back in.
  const file = page.getByRole('button', { name: 'Pull me out of the phone' }), told = page.locator('.pocket [role=status]');
  await drag(file, ([x, y]) => [x + 40, y - 160]);
  await told.getByText('it’s back in').waitFor();
  await told.evaluate((t) => (t.textContent = ''));
  await file.focus();
  await page.keyboard.press('Enter');
  await told.getByText('it’s back in').waitFor();

  // Light and dark: like the system, or as chosen, and then on the next page too.
  const system = await page.evaluate(() => (matchMedia('(prefers-color-scheme: dark)').matches ? 'dark' : 'light')), other = system === 'dark' ? 'light' : 'dark';
  // Asked for no motion, a colour still takes a frame to change.
  const is = (want) => page.waitForFunction((want) => !document.querySelector('.turning') && (getComputedStyle(document.body).backgroundColor === 'rgb(17, 26, 29)') === (want === 'dark'), want, { timeout: 3000 }).then(() => true, () => false);
  const pictures = () => page.locator('source[media=all]').count();
  const choose = async (name) => {
    await page.evaluate(() => scrollTo({ top: 0, behavior: 'instant' }));
    await press(page.getByRole('button', { name: 'Light or dark', exact: true }));
    await press(page.locator('#sky').getByRole('button', { name }));
    await page.waitForFunction(() => !document.querySelector('#sky').matches(':popover-open'));
  };
  need(await is(system), "doesn't start like the system");
  await choose(other === 'dark' ? 'Dark' : 'Light');
  need(await is(other), `doesn't turn ${other}`);
  need((await pictures()) > 0 === (other === 'dark'), `shows the wrong pictures when it is ${other}`);
  await page.reload();
  need(await is(other), 'forgets light or dark on the next page');
  await choose('System');
  need((await is(system)) && (await page.evaluate(() => localStorage.length)) === 0, "doesn't go back to the system's choice");
  await page.locator('button.sun').focus();
  await page.keyboard.press('Enter');
  need(await is(other), "doesn't turn when the sun is pressed");
  await page.keyboard.press('Enter');
  need(await is(system), "doesn't turn back when the moon is pressed");

  // The boat crosses the river on the way down, and can be pushed.
  const boat = page.locator('.sunny .boat').first(), at = async () => (await boat.boundingBox()).x, end = () => page.evaluate(() => scrollTo({ top: document.querySelector('.hero').offsetHeight - innerHeight, behavior: 'instant' }));
  const from = await at();
  await end();
  await page.waitForTimeout(moves ? 700 : 50);
  const to = await at();
  if (moves) {
    need(to > from + 60, "doesn't let the boat sail");
    await drag(boat, ([x, y]) => [x - 120, y]);
    need((await at()) < to - 60, "doesn't let the boat be pushed");
  } else need(to === from, 'moves the boat for someone who asked for no motion');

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
  for (const useless of ['.device button', '.again', '.file', '.sky', '.pocket .flag', 'main button:enabled']) {
    if (await page.locator(useless).first().isVisible()) say(`shows ${useless}, which does nothing`);
  }
}
