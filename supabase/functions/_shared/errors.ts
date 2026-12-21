export type ErrorCode =
  | 'invalid_request'
  | 'not_found'
  | 'receipt_busy'
  | 'generation_busy'
  | 'unsupported_media_type'
  | 'ai_not_configured'
  | 'ai_failed'
  | 'storage_failed'
  | 'internal';

export class HttpError extends Error {
  constructor(
    readonly status: number,
    readonly code: ErrorCode,
    message: string,
  ) {
    super(message);
  }
}

export function json(body: unknown, status = 200): Response {
  return new Response(JSON.stringify(body), {
    status,
    headers: { 'Content-Type': 'application/json' },
  });
}

export function errorResponse(error: unknown): Response {
  if (error instanceof HttpError) {
    return json({ error: { code: error.code, message: error.message } }, error.status);
  }
  console.error(error);
  return json({ error: { code: 'internal', message: 'internal error' } }, 500);
}
