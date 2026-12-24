import type { APIRoute } from 'astro';
import { licenses } from '../../licenses';

export const getStaticPaths = () => Object.keys(licenses).map((part) => ({ params: { part } }));

export const GET: APIRoute = ({ params }) =>
  new Response(licenses[params.part!].map(([names, license]) => `${names.join(', ')}\n\n${license}\n`).join(`\n${'-'.repeat(80)}\n\n`));
