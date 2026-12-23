/** The river's waves, in hundredths of its width and height. The page is built with them, and river.ts lets them roll. */
export interface Wave { y: number; high: number; many: number; speed: number }
/** Where someone touched the water, and how long ago (in seconds). */
export interface Ripple { x: number; age: number; strong: number }

export const waves: Record<'far' | 'mid' | 'near', Wave> = {
  far: { y: 20, high: 9, many: 1.15, speed: 0.55 },
  mid: { y: 45, high: 7, many: 1.4, speed: 1 },
  near: { y: 76, high: 6, many: 1.05, speed: 1.6 },
};
const round = Math.PI * 2, steps = 40;

export function level(wave: Wave, x: number, shift: number): number {
  const at = (wave.many * x) / 100 + wave.speed * shift;
  return wave.y + wave.high * (0.72 * Math.sin(round * at) + 0.28 * Math.sin(round * (at * 1.7 + 0.3)));
}

/** The shape of the water below a wave, as the `d` of a path. */
export function water(height: (x: number) => number): string {
  const points = Array.from({ length: steps + 3 }, (_, i) => [((i - 1) * 100) / steps, height(((i - 1) * 100) / steps)]);
  let d = `M${points[0][0]} ${points[0][1].toFixed(2)}`;
  for (let i = 1; i < points.length - 1; i++) {
    const [x, y] = points[i], [nx, ny] = points[i + 1];
    d += `Q${x} ${y.toFixed(2)} ${(x + nx) / 2} ${((y + ny) / 2).toFixed(2)}`;
  }
  return `${d}V101H-3Z`;
}
