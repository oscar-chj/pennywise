import { HttpError } from './errors.ts';

export async function readJson(req: Request): Promise<Record<string, unknown>> {
  let body: unknown;
  try {
    body = await req.json();
  } catch {
    throw new HttpError(400, 'invalid_request', 'body must be JSON');
  }
  return body !== null && typeof body === 'object' ? body as Record<string, unknown> : {};
}

export function requirePost(req: Request): void {
  if (req.method !== 'POST') {
    throw new HttpError(405, 'invalid_request', 'POST only');
  }
}
