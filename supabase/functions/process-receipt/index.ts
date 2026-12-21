import type { SupabaseClient } from 'npm:@supabase/supabase-js@2';
import { extractReceipt, type Category } from '../_shared/ai.ts';
import { userClient } from '../_shared/auth.ts';
import { aiConfig } from '../_shared/env.ts';
import { errorResponse, HttpError, json } from '../_shared/errors.ts';
import { readJson } from '../_shared/http.ts';
import { sanitizeExtraction, sniffImage } from '../_shared/receipt-schema.ts';

const UUID = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;

Deno.serve(async (req) => {
  let db: SupabaseClient | null = null;
  let receiptId: string | null = null;

  try {
    if (req.method !== 'POST') throw new HttpError(405, 'invalid_request', 'POST only');

    // Fail before touching the row so a misconfigured deployment changes nothing.
    const config = aiConfig();

    const body = await readJson(req);
    if (typeof body.receipt_id !== 'string' || !UUID.test(body.receipt_id)) {
      throw new HttpError(400, 'invalid_request', 'receipt_id must be a uuid');
    }
    const id = body.receipt_id;
    receiptId = id;

    db = userClient(req);

    const { data: receipt, error: readError } = await db
      .from('receipts')
      .select('*')
      .eq('id', id)
      .is('deleted_at', null)
      .maybeSingle();
    if (readError) throw new HttpError(500, 'internal', readError.message);
    if (!receipt) throw new HttpError(404, 'not_found', 'receipt not found');
    if (!receipt.storage_path) {
      throw new HttpError(400, 'invalid_request', 'receipt has no storage_path');
    }

    const { data: blob, error: downloadError } = await db.storage
      .from('receipts')
      .download(receipt.storage_path);
    if (downloadError || !blob) {
      throw new HttpError(500, 'storage_failed', downloadError?.message ?? 'download failed');
    }

    const bytes = new Uint8Array(await blob.arrayBuffer());
    const mime = sniffImage(bytes);
    if (!mime) throw new HttpError(415, 'unsupported_media_type', 'expected JPEG, PNG or WebP');

    await db
      .from('receipts')
      .update({ ocr_status: 'pending', updated_at: new Date().toISOString() })
      .eq('id', id);

    // RLS already limits this to predefined + own categories.
    const { data: categoryRows, error: categoryError } = await db
      .from('categories')
      .select('id,name')
      .eq('type', 'expense')
      .is('deleted_at', null);
    if (categoryError) throw new HttpError(500, 'internal', categoryError.message);
    const categories = (categoryRows ?? []) as Category[];

    const extracted = await extractReceipt(bytes, mime, categories, config);
    const clean = sanitizeExtraction(extracted, new Set(categories.map((c) => c.id)));

    const { data: applied, error: applyError } = await db.rpc('apply_receipt_extraction', {
      p_receipt_id: id,
      p_merchant: clean.merchant,
      p_date: clean.date,
      p_total: clean.total,
      p_items: clean.items,
    });
    if (applyError) {
      if (applyError.message.includes('receipt_busy')) {
        throw new HttpError(409, 'receipt_busy', 'receipt is already being processed');
      }
      if (applyError.code === 'P0002' || applyError.message.includes('not_found')) {
        throw new HttpError(404, 'not_found', 'receipt not found');
      }
      throw new HttpError(500, 'internal', applyError.message);
    }

    return json({
      receipt: applied?.receipt ?? null,
      items: applied?.items ?? [],
      warnings: clean.warnings,
    });
  } catch (error) {
    if (error instanceof HttpError && error.code === 'ai_failed' && db && receiptId) {
      const failed = await markFailed(db, receiptId);
      if (failed) return failed;
    }
    return errorResponse(error);
  }
});

/// Extraction failures are data, not transport errors: the row keeps its last
/// good extraction and the client gets a 200 it can render.
async function markFailed(db: SupabaseClient, receiptId: string): Promise<Response | null> {
  const { error } = await db
    .from('receipts')
    .update({ ocr_status: 'failed', updated_at: new Date().toISOString() })
    .eq('id', receiptId);
  if (error) return null;

  const { data: receipt } = await db
    .from('receipts')
    .select('*')
    .eq('id', receiptId)
    .maybeSingle();
  const { data: items } = await db
    .from('receipt_items')
    .select('*')
    .eq('receipt_id', receiptId)
    .is('deleted_at', null);
  return json({ receipt, items: items ?? [], warnings: [] });
}
