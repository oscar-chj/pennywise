import { HttpError } from './errors.ts';
import { round } from './numbers.ts';

export type CleanSuggestion = {
  title: string;
  description: string;
  suggestion_type: 'alternative' | 'other';
  category_id: string | null;
  estimated_saving: number;
  period: 'monthly' | 'yearly';
};

const MAX_SUGGESTIONS = 5;

/// Drops unusable suggestions, maps unknown categories to null, and clamps each
/// saving to the caller's real spend so the model cannot promise money that is
/// not there.
export function sanitizeSuggestions(
  raw: unknown,
  categoryIds: Set<string>,
  capFor: (categoryId: string | null) => number,
): CleanSuggestion[] {
  if (!raw || typeof raw !== 'object') {
    throw new HttpError(502, 'ai_failed', 'model returned an unexpected shape');
  }
  const list = (raw as Record<string, unknown>).suggestions;
  if (!Array.isArray(list)) {
    throw new HttpError(502, 'ai_failed', 'suggestions is not an array');
  }

  const out: CleanSuggestion[] = [];
  for (const entry of list) {
    if (out.length === MAX_SUGGESTIONS) break;
    if (!entry || typeof entry !== 'object') continue;
    const value = entry as Record<string, unknown>;

    const title = text(value.title, 120);
    const description = text(value.description, 2000);
    const type = value.suggestion_type === 'alternative' || value.suggestion_type === 'other'
      ? value.suggestion_type
      : null;
    const period = value.period === 'monthly' || value.period === 'yearly'
      ? value.period
      : null;
    const amount = number(value.estimated_saving);

    if (!title || !description || !type || !period || amount === null || amount <= 0) continue;

    const categoryId = typeof value.category_id === 'string' && categoryIds.has(value.category_id)
      ? value.category_id
      : null;
    const cap = capFor(categoryId) * (period === 'yearly' ? 12 : 1);
    const saving = round(Math.min(amount, cap), 2);
    if (!(saving > 0)) continue;

    out.push({
      title,
      description,
      suggestion_type: type,
      category_id: categoryId,
      estimated_saving: saving,
      period,
    });
  }
  return out;
}

function text(value: unknown, max: number): string | null {
  if (typeof value !== 'string') return null;
  const trimmed = value.trim();
  if (trimmed === '' || trimmed.length > max) return null;
  return trimmed;
}

function number(value: unknown): number | null {
  if (typeof value === 'number') return Number.isFinite(value) ? value : null;
  if (typeof value === 'string' && value.trim() !== '') {
    const parsed = Number(value);
    return Number.isFinite(parsed) ? parsed : null;
  }
  return null;
}
