import { deepStrictEqual, strictEqual, throws } from 'node:assert/strict';
import { sanitizeExtraction, sniffImage } from '../_shared/receipt-schema.ts';

const CATEGORIES = new Set(['cat-food', 'cat-home']);
const TODAY = new Date('2026-12-16T00:00:00Z');

Deno.test('rejects structurally invalid items and keeps the rest', () => {
  const result = sanitizeExtraction({
    merchant: '  Tesco  ',
    date: '2026-12-15',
    total: 5.5,
    items: [
      { name: 'Milk', quantity: 2, price: 4.5, category_id: 'cat-food' },
      { name: '   ', price: 1 },
      { name: 'x'.repeat(121), price: 1 },
      { name: 'Negative', price: -1 },
      { name: 'Zero quantity', quantity: 0, price: 1 },
      { name: 42, price: 1 },
      { name: 'Unknown category', price: 1, category_id: 'nope' },
      { name: 'No price' },
    ],
  }, CATEGORIES, TODAY);

  strictEqual(result.merchant, 'Tesco');
  strictEqual(result.items.length, 2);
  deepStrictEqual(
    result.items.map((item) => item.name),
    ['Milk', 'Unknown category'],
  );
  strictEqual(result.items[1].category_id, null);
  strictEqual(result.warnings.filter((w) => w.code === 'item_dropped').length, 6);
  deepStrictEqual(
    result.warnings.filter((w) => w.code === 'category_unknown').map((w) => w.item_index),
    [6],
  );
});

Deno.test('rounds to column precision', () => {
  const result = sanitizeExtraction({
    total: '12.345',
    items: [{ name: 'Weighed', quantity: 0.34567, price: 12.345 }],
  }, CATEGORIES, TODAY);

  strictEqual(result.total, 12.35);
  strictEqual(result.items[0].price, 12.35);
  strictEqual(result.items[0].quantity, 0.3457);
});

Deno.test('invalid and future dates become null with a warning', () => {
  for (const date of ['2026-02-30', '2026-12-17', '15/12/2026', 'nope']) {
    const result = sanitizeExtraction({ date, items: [] }, CATEGORIES, TODAY);
    strictEqual(result.date, null);
    deepStrictEqual(result.warnings.map((w) => w.code), ['date_invalid']);
  }

  strictEqual(
    sanitizeExtraction({ date: '2026-12-16' }, CATEGORIES, TODAY).date,
    '2026-12-16',
  );
});

Deno.test('reports a total mismatch over one cent', () => {
  const twoCents = sanitizeExtraction({
    total: 4.52,
    items: [{ name: 'A', price: 4.5 }],
  }, CATEGORIES, TODAY);
  deepStrictEqual(twoCents.warnings.map((w) => w.code), ['total_mismatch']);

  const oneCent = sanitizeExtraction({
    total: 4.51,
    items: [{ name: 'A', price: 4.5 }],
  }, CATEGORIES, TODAY);
  deepStrictEqual(oneCent.warnings, []);
});

Deno.test('caps items at 200', () => {
  const items = Array.from({ length: 205 }, (_, i) => ({ name: `Item ${i}`, price: 1 }));
  const result = sanitizeExtraction({ items }, CATEGORIES, TODAY);
  strictEqual(result.items.length, 200);
  deepStrictEqual(result.warnings.map((w) => w.code), ['item_dropped']);
});

Deno.test('rejects payloads that are not an extraction', () => {
  throws(() => sanitizeExtraction(null, CATEGORIES), /unexpected shape/);
  throws(() => sanitizeExtraction([], CATEGORIES), /unexpected shape/);
  throws(() => sanitizeExtraction({ items: 'nope' }, CATEGORIES), /items is not an array/);
});

Deno.test('sniffs image magic bytes, not headers', () => {
  strictEqual(sniffImage(new Uint8Array([0xff, 0xd8, 0xff, 0x00])), 'image/jpeg');
  strictEqual(sniffImage(new Uint8Array([0x89, 0x50, 0x4e, 0x47, 0x0d])), 'image/png');
  strictEqual(
    sniffImage(new Uint8Array([0x52, 0x49, 0x46, 0x46, 0, 0, 0, 0, 0x57, 0x45, 0x42, 0x50])),
    'image/webp',
  );
  strictEqual(sniffImage(new Uint8Array([0, 0, 0, 0x18, 0x66, 0x74, 0x79, 0x70])), null);
  strictEqual(sniffImage(new Uint8Array([])), null);
});
