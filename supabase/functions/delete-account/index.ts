import type { SupabaseClient } from 'npm:@supabase/supabase-js@2';
import { callerId, serviceClient } from '../_shared/auth.ts';
import { errorResponse, HttpError } from '../_shared/errors.ts';

Deno.serve(async (req) => {
  try {
    if (req.method !== 'POST') throw new HttpError(405, 'invalid_request', 'POST only');
    const uid = await callerId(req);
    const admin = serviceClient();

    // Storage has no cascade, and deleting the auth user first would orphan
    // private images forever. Clean up first, retry once, then delete.
    try {
      await removeAllReceipts(admin, uid);
    } catch {
      await removeAllReceipts(admin, uid);
    }

    const { error } = await admin.auth.admin.deleteUser(uid);
    if (error) throw new HttpError(500, 'internal', error.message);

    return new Response(null, { status: 204 });
  } catch (error) {
    return errorResponse(error);
  }
});

async function removeAllReceipts(admin: SupabaseClient, uid: string): Promise<void> {
  for (;;) {
    const { data, error } = await admin.storage.from('receipts').list(uid, { limit: 100 });
    if (error) throw new HttpError(500, 'storage_failed', error.message);
    if (!data || data.length === 0) return;

    const paths = data.map((object) => `${uid}/${object.name}`);
    const { error: removeError } = await admin.storage.from('receipts').remove(paths);
    if (removeError) throw new HttpError(500, 'storage_failed', removeError.message);

    if (data.length < 100) return;
  }
}
