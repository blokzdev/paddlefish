import { defineCollection } from 'astro:content';
import { glob } from 'astro/loaders';
import { z } from 'astro/zod';

export const collections = {
  guides: defineCollection({
    loader: glob({ base: 'src/guides', pattern: '*.md' }),
    schema: z.object({
      order: z.number(),
      name: z.string(),
      title: z.string(),
      description: z.string(),
      lead: z.string(),
      screens: z.array(z.string()),
      alt: z.array(z.string()),
    }),
  }),
  // The same words as in the app and in the releases.
  docs: defineCollection({ loader: glob({ base: '../docs', pattern: ['PRIVACY.md', 'TERMS.md', 'CHANGES.md'] }) }),
};
