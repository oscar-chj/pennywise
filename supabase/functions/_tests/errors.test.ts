import { deepStrictEqual, strictEqual } from 'node:assert/strict';
import { HttpError, errorResponse } from '../_shared/errors.ts';
import { readJson } from '../_shared/http.ts';

Deno.test('HttpError maps to its status and code', async () => {
  const response = errorResponse(new HttpError(409, 'receipt_busy', 'busy'));
  strictEqual(response.status, 409);
  deepStrictEqual(await response.json(), {
    error: { code: 'receipt_busy', message: 'busy' },
  });
});

Deno.test('unknown errors map to an opaque 500', async () => {
  const original = console.error;
  console.error = () => {};
  try {
    const response = errorResponse(new Error('secret detail'));
    strictEqual(response.status, 500);
    deepStrictEqual(await response.json(), {
      error: { code: 'internal', message: 'internal error' },
    });
  } finally {
    console.error = original;
  }
});

Deno.test('readJson rejects a non-JSON body but accepts objects and null', async () => {
  const bad = new Request('http://x', { method: 'POST', body: 'nope' });
  const error = await readJson(bad).then(() => null, (e) => e);
  strictEqual(error instanceof HttpError, true);
  strictEqual((error as HttpError).status, 400);

  const object = new Request('http://x', { method: 'POST', body: '{"a":1}' });
  deepStrictEqual(await readJson(object), { a: 1 });

  const empty = new Request('http://x', { method: 'POST', body: 'null' });
  deepStrictEqual(await readJson(empty), {});
});
