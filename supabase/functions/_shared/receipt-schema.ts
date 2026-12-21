import { HttpError } from './errors.ts';
import { round } from './numbers.ts';

export type Warning = {
  code: 'item_dropped' | 'total_mismatch' | 'date_invalid' | 'category_unknown';
  message: string;
  item_index?: number;
};

export type CleanItem = {
  name: string;
  quantity: number | null;
  price: number;
  category_id: string | null;
};

export type CleanExtraction = {
  merchant: string | null;
  date: string | null;
  total: number | null;
  items: CleanItem[];
  warnings: Warning[];
};

const MAX_ITEMS = 200;

/// The model's output is treated as untrusted input: invalid items are dropped
/// (the user re-enters them) rather than repaired, and only a payload that is
/// not an object with an items array is a hard failure.
export function sanitizeExtraction(
  raw: unknown,
  categoryIds: Set<string>,
  today: Date = new Date(),
): CleanExtraction {
  if (!raw || typeof raw !== 'object' || Array.isArray(raw)) {
    throw new HttpError(502, 'ai_failed', 'model returned an unexpected shape');
  }
  const value = raw as Record<string, unknown>;
  if (value.items !== undefined && value.items !== null && !Array.isArray(value.items)) {
    throw new HttpError(502, 'ai_failed', 'items is not an array');
  }

  const warnings: Warning[] = [];

  const merchantText = asString(value.merchant);
  const merchant = merchantText === null ? null : merchantText.slice(0, 120);

  let date = asString(value.date);
  if (date !== null && !isPastDate(date, today)) {
    warnings.push({ code: 'date_invalid', message: `ignored date "${date}"` });
    date = null;
  }

  const rawTotal = asNumber(value.total);
  const total = rawTotal === null || rawTotal < 0 ? null : round(rawTotal, 2);

  const rawItems = (value.items ?? []) as unknown[];
  const items: CleanItem[] = [];
  const kept = rawItems.slice(0, MAX_ITEMS);
  if (rawItems.length > MAX_ITEMS) {
    warnings.push({
      code: 'item_dropped',
      message: `only the first ${MAX_ITEMS} items were kept`,
      item_index: MAX_ITEMS,
    });
  }

  kept.forEach((entry, index) => {
    const item = parseItem(entry);
    if (item === null) {
      warnings.push({ code: 'item_dropped', message: 'line is not usable', item_index: index });
      return;
    }
    let categoryId: string | null = null;
    if (item.categoryId !== null) {
      if (categoryIds.has(item.categoryId)) {
        categoryId = item.categoryId;
      } else {
        warnings.push({
          code: 'category_unknown',
          message: `unknown category ${item.categoryId}`,
          item_index: index,
        });
      }
    }
    items.push({
      name: item.name,
      quantity: item.quantity === null ? null : round(item.quantity, 4),
      price: round(item.price, 2),
      category_id: categoryId,
    });
  });

  if (total !== null && items.length > 0) {
    const sum = round(items.reduce((acc, item) => acc + item.price, 0), 2);
    if (Math.abs(Math.round(sum * 100) - Math.round(total * 100)) > 1) {
      warnings.push({
        code: 'total_mismatch',
        message: `items add up to ${sum}, receipt total is ${total}`,
      });
    }
  }

  return { merchant, date, total, items, warnings };
}

/// JPEG / PNG / WebP by magic bytes; the stored Content-Type is never trusted.
export function sniffImage(bytes: Uint8Array): string | null {
  if (bytes.length >= 3 && bytes[0] === 0xff && bytes[1] === 0xd8 && bytes[2] === 0xff) {
    return 'image/jpeg';
  }
  if (
    bytes.length >= 4 && bytes[0] === 0x89 && bytes[1] === 0x50 &&
    bytes[2] === 0x4e && bytes[3] === 0x47
  ) {
    return 'image/png';
  }
  if (
    bytes.length >= 12 && bytes[0] === 0x52 && bytes[1] === 0x49 &&
    bytes[2] === 0x46 && bytes[3] === 0x46 && bytes[8] === 0x57 &&
    bytes[9] === 0x45 && bytes[10] === 0x42 && bytes[11] === 0x50
  ) {
    return 'image/webp';
  }
  return null;
}

function parseItem(
  raw: unknown,
): { name: string; quantity: number | null; price: number; categoryId: string | null } | null {
  if (!raw || typeof raw !== 'object' || Array.isArray(raw)) return null;
  const value = raw as Record<string, unknown>;

  const name = asString(value.name);
  if (name === null || name.length > 120) return null;

  const price = asNumber(value.price);
  if (price === null || price < 0) return null;

  const quantity = asNumber(value.quantity);
  if (quantity !== null && quantity <= 0) return null;

  return { name, quantity, price, categoryId: asString(value.category_id) };
}

function asString(value: unknown): string | null {
  if (typeof value !== 'string') return null;
  const trimmed = value.trim();
  return trimmed === '' ? null : trimmed;
}

function asNumber(value: unknown): number | null {
  if (typeof value === 'number') return Number.isFinite(value) ? value : null;
  if (typeof value === 'string' && value.trim() !== '') {
    const parsed = Number(value);
    return Number.isFinite(parsed) ? parsed : null;
  }
  return null;
}

function isPastDate(value: string, today: Date): boolean {
  if (!/^\d{4}-\d{2}-\d{2}$/.test(value)) return false;
  const parsed = new Date(`${value}T00:00:00Z`);
  if (Number.isNaN(parsed.getTime())) return false;
  if (parsed.toISOString().slice(0, 10) !== value) return false;
  return value <= today.toISOString().slice(0, 10);
}
