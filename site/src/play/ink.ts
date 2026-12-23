/** A pen: thin where it hurries, thick where it lingers. */
export type Point = readonly [x: number, y: number, time: number];

const width = (speed: number) => Math.max(0.9, 2.5 - speed * 1.1);
const mid = (a: number[], b: number[]) => `${((a[0] + b[0]) / 2).toFixed(1)} ${((a[1] + b[1]) / 2).toFixed(1)}`;

/** The outline of one stroke, as the `d` of a path. */
export function ink(points: readonly Point[]): string {
  if (points.length < 3) {
    const [x, y] = points[0];
    return `M${x - 1.8} ${y}a1.8 1.8 0 1 0 3.6 0a1.8 1.8 0 1 0 -3.6 0Z`;
  }
  const left: number[][] = [], right: number[][] = [];
  let half = width(0.4);
  points.forEach(([x, y, time], i) => {
    const [ax, ay, at] = points[Math.max(0, i - 1)], [bx, by] = points[Math.min(points.length - 1, i + 1)];
    const long = Math.hypot(bx - ax, by - ay) || 1;
    half += (width(Math.hypot(x - ax, y - ay) / Math.max(1, time - at)) - half) * 0.25;
    const end = Math.min(i, points.length - 1 - i);
    const now = half * Math.min(1, 0.35 + end * 0.22);
    left.push([x - ((by - ay) / long) * now, y + ((bx - ax) / long) * now]);
    right.unshift([x + ((by - ay) / long) * now, y - ((bx - ax) / long) * now]);
  });
  const around = [...left, ...right];
  return `M${mid(around.at(-1)!, around[0])}` + around.map((p, i) => `Q${p[0].toFixed(1)} ${p[1].toFixed(1)} ${mid(p, around[(i + 1) % around.length])}`).join('') + 'Z';
}
