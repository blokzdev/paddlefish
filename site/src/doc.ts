import { getEntry } from 'astro:content';

/** One of the texts in docs/, without its title: the page has that already. */
export async function doc(id: 'privacy' | 'terms' | 'changes') {
  const html = (await getEntry('docs', id))?.rendered?.html;
  if (!html) throw new Error(`There is no text called ${id}.`);
  return html.replace(/<h1.*?<\/h1>/s, '');
}
