import { deepStrictEqual, strictEqual } from 'node:assert/strict';
import { sanitizeSuggestions } from '../_shared/savings-schema.ts';

const CATEGORIES = new Set(['cat-food']);
const CAPS = new Map<string | null, number>([
  ['cat-food', 100],
  [null, 300],
]);
const capFor = (categoryId: string | null) => CAPS.get(categoryId) ?? 0;

function suggestion(overrides: Record<string, unknown> = {}) {
  return {
    title: 'Swap brands',
    description: 'Buy the store brand for staples.',
    suggestion_type: 'alternative',
    category_id: 'cat-food',
    estimated_saving: 50,
    period: 'monthly',
    ...overrides,
  };
}

Deno.test('clamps saving to category spend', () => {
  const result = sanitizeSuggestions(
    { suggestions: [suggestion({ estimated_saving: 5000 })] },
    CATEGORIES,
    capFor,
  );
  strictEqual(result.length, 1);
  strictEqual(result[0].estimated_saving, 100);
});

Deno.test('yearly suggestions clamp against a year of spend', () => {
  const result = sanitizeSuggestions(
    { suggestions: [suggestion({ estimated_saving: 5000, period: 'yearly' })] },
    CATEGORIES,
    capFor,
  );
  strictEqual(result[0].estimated_saving, 1200);
});

Deno.test('unknown category falls back to the overall cap', () => {
  const result = sanitizeSuggestions(
    { suggestions: [suggestion({ category_id: 'other', estimated_saving: 5000 })] },
    CATEGORIES,
    capFor,
  );
  strictEqual(result[0].category_id, null);
  strictEqual(result[0].estimated_saving, 300);
});

Deno.test('drops unusable suggestions', () => {
  const result = sanitizeSuggestions({
    suggestions: [
      suggestion({ title: '   ' }),
      suggestion({ title: 'x'.repeat(121) }),
      suggestion({ description: '' }),
      suggestion({ suggestion_type: 'subscription' }),
      suggestion({ period: 'weekly' }),
      suggestion({ estimated_saving: 0 }),
      suggestion({ estimated_saving: -5 }),
      suggestion({ estimated_saving: 'abc' }),
      'not an object',
      suggestion({ title: 'Kept' }),
    ],
  }, CATEGORIES, capFor);

  strictEqual(result.length, 1);
  strictEqual(result[0].title, 'Kept');
});

Deno.test('caps the batch at five', () => {
  const result = sanitizeSuggestions(
    { suggestions: Array.from({ length: 9 }, (_, i) => suggestion({ title: `S${i}` })) },
    CATEGORIES,
    capFor,
  );
  strictEqual(result.length, 5);
});

Deno.test('drops suggestions with no spend to clamp against', () => {
  const result = sanitizeSuggestions(
    { suggestions: [suggestion()] },
    CATEGORIES,
    () => 0,
  );
  deepStrictEqual(result, []);
});
