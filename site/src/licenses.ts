import { readFileSync } from 'node:fs';
import { join } from 'node:path';
import { gunzipSync } from 'node:zlib';

// The build runs this from a folder of its own, but always starts in site/.
const inApp = (path: string) => readFileSync(join(process.cwd(), '..', path));
type Part = [names: string[], license: string];

/** What tool/licenses.py gathered for the app. */
const packed = (name: string): Part[] => JSON.parse(gunzipSync(inApp(`assets/licenses/${name}.gz`)).toString()).texts;
const font = (name: string) => inApp(`assets/fonts/${name}.txt`).toString();

export const licenses: Record<string, Part[]> = {
  pdfium: packed('pdfium'),
  android: packed('android'),
  fonts: [
    [['Arimo', 'Bricolage Grotesque', 'Caveat', 'Cousine', 'Dancing Script', 'Instrument Sans', 'Mrs Saint Delafield', 'Noto Sans', 'Noto Serif', 'Tinos'], font('OFL')],
    [['Homemade Apple'], font('HomemadeApple-LICENSE')],
  ],
};

/** The Dart packages that the app asks for by name. */
export const packages = [...inApp('pubspec.lock').toString().matchAll(/^ {2}(\w+):\n {4}dependency: "direct main"\n {4}description:\n {6}name: /gm)].map((m) => m[1]);
