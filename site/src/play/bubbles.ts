/** Air that goes up through the water: a few circles, and then nothing is left of them. */
export function bubbles(place: HTMLElement, x: number, y: number, many = 7) {
  if (matchMedia('(prefers-reduced-motion: reduce)').matches) return;
  for (let i = 0; i < many; i++) {
    const one = document.createElement('i'), size = 5 + Math.random() * 13, side = (Math.random() - 0.5) * 70;
    one.className = 'bubble';
    one.style.cssText = `left:${x - size / 2}px;top:${y - size / 2}px;width:${size}px;height:${size}px`;
    place.append(one);
    one.animate([
      { transform: 'scale(.3)', opacity: 0 }, { opacity: 0.9, offset: 0.15 },
      { transform: `translate(${side * 0.8}px, -70px)`, offset: 0.45 }, { transform: `translate(${side * 0.4}px, -${150 + Math.random() * 110}px) scale(1.15)`, opacity: 0 },
    ], { duration: 1300 + Math.random() * 1100, delay: i * 45, easing: 'ease-out', fill: 'both' }).onfinish = () => one.remove();
  }
}
