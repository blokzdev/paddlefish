// Packs the screens for the website without losing anything. The site makes the sizes it needs from them.
const fs = require('fs'), path = require('path'), root = path.join(__dirname, '../..');
const sharp = require(path.join(root, 'site/node_modules/sharp'));
(async () => {
  const to = path.join(root, 'site/src/pictures');
  fs.mkdirSync(to, { recursive: true });
  for (const file of fs.readdirSync(path.join(root, 'build/shots'))) {
    const [, theme, name] = file.match(/^site_(light|dark)_(.+)\.png$/) ?? [];
    if (!name) continue;
    await sharp(path.join(root, 'build/shots', file)).webp({ nearLossless: true, quality: 60, effort: 5 }).toFile(path.join(to, `${name.replace('_', '-')}-${theme}.webp`));
  }
  await sharp(path.join(root, 'build/shots/cover.png')).resize(480).webp({ quality: 82 }).toFile(path.join(to, 'cover.webp'));
})();
