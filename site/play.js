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

  // It is theirs as soon as they tap it, as far as the scene has come, and the tap counts.
  const scenes = page.locator('.scenes'), scene = (name) => press(scenes.getByRole('button', { name, exact: true })), take = device.locator('.take');
  need(await device.locator('.desk').evaluate((d) => d.inert), 'lets the keyboard into the document while the phone plays');
  await scene('Read'); // Whatever moment this is.
  await page.waitForTimeout(moves ? 800 : 50);
  const box = await device.locator('.dock').getByText('Redact', { exact: true }).evaluate((e) => (({ x, y, width, height }) => [x + width / 2, y + height / 2])(e.getBoundingClientRect()));
  await (touch ? page.touchscreen.tap(...box) : page.mouse.click(...box));
  need((await device.getAttribute('data-tool')) === 'redact', "doesn't do what the tap that took it asked for");
  await press(device.getByRole('button', { name: 'Back to the demo' }));
  need(await device.locator('.desk').evaluate((d) => d.inert), "doesn't go back to the show");
  await take.focus();
  await page.keyboard.press('Enter');
  need(await page.evaluate(() => !!document.activeElement.closest('.dock')), 'loses the keyboard when the document is handed over');
  await tool('Annotate');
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
  await page.waitForFunction(() => document.querySelector('.line').getBoundingClientRect().bottom < document.querySelector('.below').getBoundingClientRect().top).catch(() => say("doesn't bring the line into sight"));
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
  await press(device.getByRole('button', { name: 'Dark', exact: true }));
  need((await device.locator('.sheet').getAttribute('data-paper')) === 'night', "doesn't change the paper");
  // Below the surface the bar at the top is dark as well.
  const sea = page.locator('.more');
  await sea.evaluate((e) => e.scrollIntoView({ block: 'start', behavior: 'instant' }));
  await page.waitForTimeout(300);
  need(await has(page.locator('header'), 'under').catch(() => false), "doesn't take the bar under water");
  await audit?.('under water: ');

  // The fish comes to the pointer, but never swims behind the rows. On a phone it stays beside the title.
  if (moves) {
    const rows = await sea.locator('li').evaluateAll((all) => all.map((r) => (({ x, y, width, height }) => [x + width / 2, y + height / 2])(r.getBoundingClientRect())));
    for (const at of [rows[0], rows[4], rows[1]]) {
      await page.mouse.move(...at);
      await page.waitForTimeout(900);
      const [over, seen] = await sea.evaluate((s) => {
        const [f, l] = ['.fish', 'ul'].map((e) => s.querySelector(e).getBoundingClientRect());
        return [f.right > l.left + 1 && f.left < l.right && f.bottom > l.top + 1 && f.top < l.bottom, f.left > -1 && f.left < innerWidth - f.width / 2];
      });
      need(!over, 'lets the fish swim behind the rows');
      need(seen, 'has no fish in the water');
    }
  }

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
  // The pictures of the app are on the next page.
  const home = page.url();
  await page.goto(new URL('/download', home).href);
  need(await is(other), 'forgets light or dark on the next page');
  need((await pictures()) > 0 === (other === 'dark'), `shows the wrong pictures when it is ${other}`);
  await choose(system === 'dark' ? 'Dark' : 'Light');
  need((await is(system)) && (await pictures()) > 0 === (system === 'dark'), `keeps the wrong pictures when it turns ${system}`);
  await page.goto(home);
  await choose('System');
  need((await is(system)) && (await page.evaluate(() => localStorage.length)) === 0, "doesn't go back to the system's choice");
  await page.locator('button.sun').focus();
  await page.keyboard.press('Enter');
  need(await is(other), "doesn't turn when the sun is pressed");
  await page.keyboard.press('Enter');
  need(await is(system), "doesn't turn back when the moon is pressed");

  // The boat crosses the river on the way down, and can be pushed. Without motion there isn't always room for it.
  const boat = page.locator('.sunny .boat').first(), at = async () => (await boat.boundingBox())?.x, end = () => page.evaluate(() => scrollTo({ top: document.querySelector('.hero').offsetHeight - innerHeight, behavior: 'instant' }));
  const from = await at();
  await end();
  await page.waitForTimeout(moves ? 700 : 50);
  const to = await at();
  if (moves) {
    need(to > from + 60, "doesn't let the boat sail");
    const way = touch ? 1 : -1;
    await drag(boat, ([x, y]) => [x + way * 120, y]);
    need(((await at()) - to) * way > 60, "doesn't let the boat be pushed");
  } else need(to === from, 'moves the boat for someone who asked for no motion');

  // The sheet folds on the way down, and is a fish at the end.
  const shape = () => page.locator('.folding .paper').first().getAttribute('d');
  const before = await shape();
  await page.locator('.folding').evaluate((f) => f.scrollIntoView({ block: 'start', behavior: 'instant' }));
  await page.waitForTimeout(150);
  need((await shape()).startsWith('M226 0C96 28'), "doesn't end as a fish");
  if (moves) need(before !== (await shape()), "doesn't fold");
}

const scenes = {
  'Fill & sign': ['Fill in a form and sign it', "doesn't fill in and sign", (d) => d.querySelectorAll('.line path').length === 2 && d.querySelector('.name').value === 'Robin Vale'],
  Edit: ['Change text right on the page', "doesn't fix the typo", (d) => /dry socks, a sun hat and/.test(d.innerText)],
  'Annotate': ['Highlights, drawings and comments', "doesn't highlight", (d) => d.querySelectorAll('.yellow.word').length === 3 && d.querySelectorAll('.green.word').length === 3 && d.querySelectorAll('.pink.word').length === 2],
  Redact: ['Black out', "doesn't redact", (d) => d.querySelectorAll('.word.box').length === 3 && !/555-0132|example\.com/.test(d.innerHTML)],
  Pages: ['Put pages in order', "doesn't put the pages in order", (d) => d.querySelector('.list i').textContent === '2' && d.querySelectorAll('.gone').length === 1],
  Read: ['dark pages', "doesn't end on dark pages", (d) => d.querySelector('.sheet').dataset.paper === 'night'],
};
export const names = Object.keys(scenes);

/** The phone plays its scenes on the document itself, one that was picked or one after another, and it can be stopped. */
export async function show(page, say, { touch, moves, audit, only = names }) {
  const list = page.locator('.scenes'), press = (name) => { const what = list.getByRole('button', { name, exact: true }); return touch ? what.tap() : what.click(); };
  const done = () => page.evaluate(() => [...document.querySelectorAll('[aria-pressed=true][data-scene]')].map((s) => [s.textContent, s.style.getPropertyValue('--done')])[0]);
  if (moves) {
    // It starts by itself once it is in sight, stands still when asked to, and goes on to the next.
    await page.locator('.device').evaluate((d) => d.scrollIntoView({ block: 'end', behavior: 'instant' }));
    await page.waitForFunction(() => document.querySelector('.playing [data-tool=sign][aria-pressed=true]'));
    await press('Pause');
    const then = await done();
    await page.waitForTimeout(300);
    if (then[1] === '' || `${then}` !== `${await done()}`) say("doesn't stand still when it is paused");
    // The tab of the scene is as full as the scene is far.
    const full = await list.locator('[aria-pressed=true]').evaluate((tab) => new DOMMatrix(getComputedStyle(tab, '::after').transform).a);
    if (!(full > 0 && full < 1 && Math.abs(full - Number(then[1])) < 0.01)) say("doesn't show in the tab how far the scene is");
    await press('Play');
    if (only.includes('Edit')) await page.waitForFunction(() => document.querySelector('[data-scene=edit][aria-pressed=true]'), null, { timeout: 20000 }).catch(() => say("doesn't go on to the next scene"));
  }
  for (const name of only) {
    const [text, wrong, right] = scenes[name], from = Date.now();
    await press(name);
    // The finger has to be on what it presses.
    if (moves && name === 'Edit') await page.waitForFunction(() => {
      const finger = document.querySelector('.finger.down')?.getBoundingClientRect(), button = document.querySelector('.dock [data-tool=edit]').getBoundingClientRect();
      const [x, y] = finger ? [finger.x + finger.width / 2, finger.y + finger.height / 2] : [0, 0];
      return x > button.left && x < button.right && y > button.top && y < button.bottom;
    }, null, { timeout: 5000 }).catch(() => say('presses beside the button'));
    if (moves) await page.waitForFunction(() => !document.querySelector('.playing'), null, { timeout: 16000 });
    if (moves && Date.now() - from < 1500) say(`"${name}" is over at once`);
    if ((await done())[0] !== name) say(`doesn't say that it shows "${name}"`);
    await list.locator('li:visible', { hasText: text }).waitFor({ timeout: 2000 }).catch(() => say(`says something else about "${name}"`));
    if (!(await page.locator('.device').evaluate(right))) say(`${wrong} in "${name}"`);
    await audit?.(`"${name}": `);
  }
}

/** Three papers become a PDF: the first by itself, one by mouse or finger, one by keyboard. */
export async function scan(page, say, { touch, moves, audit }) {
  const need = (fine, what) => fine || say(what);
  await page.reload();
  const table = page.locator('.scan .table'), phone = page.locator('.scan .held'), paper = (name) => page.locator(`.papers [data-name=${name}]`), pick = (name) => paper(name).getByRole('button');
  const count = () => page.locator('.scan .count').textContent();
  const scanned = (many) => page.waitForFunction((many) => document.querySelector('.scan .count').textContent === many, many, { timeout: 6000 }).catch(() => say(`doesn't get to "${many}"`));
  await page.locator('.scan .over').evaluate((e) => e.scrollIntoView({ block: 'end', behavior: 'instant' }));
  await scanned('1 page');
  await page.waitForTimeout(moves ? 1500 : 300);
  need((await count()) === '1 page', 'scans more than the first page by itself');
  const over = async (name) => need(await paper(name).evaluate((p) => {
    const [page, seen] = [p, document.querySelector('.scan .view')].map((e) => e.getBoundingClientRect());
    return page.left > seen.left && page.right < seen.right && page.top > seen.top && page.bottom < seen.bottom;
  }), `isn't over the ${name} it scans`);
  await over('receipt');
  await audit?.('one page scanned: ');

  if (moves) {
    if (touch) {
      const { x, y, width } = await table.boundingBox(), client = await page.context().newCDPSession(page);
      const swipe = async (dx, dy) => {
        const at = (part) => [{ x: x + width / 2 + dx * part, y: y + 300 + dy * part }], send = (type, touchPoints) => client.send('Input.dispatchTouchEvent', { type, touchPoints });
        await send('touchStart', at(0));
        for (let i = 1; i <= 12; i++) {
          await send('touchMove', at(i / 12));
          await page.waitForTimeout(16);
        }
        await send('touchEnd', []);
      };
      const top = await page.evaluate(() => scrollY);
      await swipe(0, 150);
      need((await page.evaluate(() => scrollY)) < top - 100, "doesn't let a finger on the table scroll the page");
      await swipe(0, -150);
      await swipe(-190, 0);
    } else {
      const { x, y, width, height } = await paper('letter').boundingBox();
      await page.mouse.move(x + width / 2, y + height / 2, { steps: 5 });
    }
    // The corners end up on those of the page.
    await page.waitForFunction(() => {
      const page = document.querySelector('.papers [data-name=letter]').getBoundingClientRect(), found = document.querySelector('.scan .corners').getBoundingClientRect();
      return document.querySelector('.scan .hint').textContent === 'Hold still' && ['left', 'top', 'right', 'bottom'].every((side) => Math.abs(page[side] - found[side]) < 5);
    }, null, { timeout: 4000, polling: 'raf' }).catch(() => say("doesn't find the edges of the page"));
  } else await (touch ? pick('letter').tap() : pick('letter').click());
  await scanned('2 pages');
  await over('letter');
  await pick('recipe').focus();
  await page.keyboard.press('Enter');
  await scanned('3 pages');
  await page.waitForFunction(() => {
    const [screen, ...words] = [document.querySelector('.pdf'), ...document.querySelectorAll('.pdf em')].map((e) => e.getBoundingClientRect());
    return document.querySelector('.hits').textContent === '1 of 2' && words.length === 2 && words.every((w) => w.top > screen.top + 50 && w.bottom < screen.bottom - 60 && w.left > screen.left && w.right < screen.right);
  }, null, { timeout: 5000 }).catch(() => say("doesn't find the word in the PDF"));
  need(/3 pages are one PDF/.test(await page.locator('.scan [role=status]').textContent()), "doesn't say what came of it");
  await audit?.('all pages scanned: ');
  await phone.getByRole('button', { name: 'Scan again' }).focus();
  await page.keyboard.press('Enter');
  await page.waitForTimeout(moves ? 1200 : 50);
  need((await count()) === '' && (await page.locator('.papers .done').count()) === 0 && (await page.locator('.pdf').isHidden()), "doesn't start over");
  need(await pick('receipt').evaluate((p) => p === document.activeElement), 'loses the keyboard when it starts over');
}

/** Without scripts it is all there to read, and nothing asks for a click it can't answer. */
export async function read(page, say) {
  for (const text of ['Smooth sailing for every PDF', 'maya.lindqvist@example.com', 'Fill in a form and sign it', 'The words underneath are removed from the file', 'Reader view turns small print', 'Make a PDF smaller', 'The scanner finds the edges', 'Pancakes']) {
    if (!(await page.getByText(text).first().isVisible())) say(`doesn't show "${text}"`);
  }
  for (const useless of ['.device button', '.pick', '.own', '.sky', '.again', 'main button:enabled']) {
    if (await page.locator(useless).first().isVisible()) say(`shows ${useless}, which does nothing`);
  }
}
