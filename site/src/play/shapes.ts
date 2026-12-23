/** Half a fish, and half a sheet of paper that has as many corners to move. The fold runs along y = 0. */
const swimming = [226, 0, 96, 28, 76, 98, -16, 98, -72, 98, -104, 62, -122, 34, -142, 62, -172, 94, -216, 112, -214, 66, -200, 26, -166, 0];
const flat = [200, 0, 200, 47, 200, 94, 200, 141, 90, 141, -20, 141, -90, 141, -130, 141, -165, 141, -200, 141, -200, 94, -200, 47, -200, 0];

/** Somewhere between the sheet (0) and the fish (1). */
export function shape(at: number): string {
  const p = flat.map((from, i) => +(from + (swimming[i] - from) * at).toFixed(1));
  return `M${p[0]} ${p[1]}` + [2, 8, 14, 20].map((i) => `C${p.slice(i, i + 6).join(' ')}`).join('') + 'Z';
}

export const fish = shape(1);
