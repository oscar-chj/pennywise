import { createClient, type SupabaseClient } from 'npm:@supabase/supabase-js@2';
import { HttpError } from './errors.ts';
import { requireEnv } from './env.ts';

function client(authHeader?: string): SupabaseClient {
  return createClient(
    requireEnv('SUPABASE_URL'),
    requireEnv('SUPABASE_ANON_KEY'),
    {
      global: authHeader ? { headers: { Authorization: authHeader } } : {},
      auth: { persistSession: false, autoRefreshToken: false },
    },
  );
}

/// Caller-scoped client: every PostgREST/Storage call runs under RLS as the user.
export function userClient(req: Request): SupabaseClient {
  const auth = req.headers.get('Authorization');
  if (!auth) throw new HttpError(401, 'invalid_request', 'missing Authorization header');
  return client(auth);
}

export function serviceClient(): SupabaseClient {
  return createClient(
    requireEnv('SUPABASE_URL'),
    requireEnv('SUPABASE_SERVICE_ROLE_KEY'),
    { auth: { persistSession: false, autoRefreshToken: false } },
  );
}

/// Verifies the bearer token with the service role and returns the user id.
export async function callerId(req: Request): Promise<string> {
  const token = req.headers.get('Authorization')?.replace(/^Bearer\s+/i, '');
  if (!token) throw new HttpError(401, 'invalid_request', 'missing Authorization header');
  const { data, error } = await serviceClient().auth.getUser(token);
  if (error || !data.user) throw new HttpError(401, 'invalid_request', 'invalid token');
  return data.user.id;
}
