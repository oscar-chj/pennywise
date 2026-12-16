import { suggestSavings } from '../_shared/ai.ts';
import { userClient } from '../_shared/auth.ts';
import { aiConfig } from '../_shared/env.ts';
import { errorResponse, HttpError, json } from '../_shared/errors.ts';
import { readJson } from '../_shared/http.ts';
import { round } from '../_shared/numbers.ts';
import { sanitizeSuggestions } from '../_shared/savings-schema.ts';

const DEFAULT_MONTHS = 3;
const MAX_MONTHS = 24;

type CategoryRow = { id: string; name: string };
type Totals = { total_income: number | string; total_expense: number | string };

Deno.serve(async (req) => {
  try {
    if (req.method !== 'POST') throw new HttpError(405, 'invalid_request', 'POST only');
    const config = aiConfig();
    const months = parseMonths((await readJson(req)).months_back);
    const db = userClient(req);

    const today = new Date();
    const end = today.toISOString().slice(0, 10);
    const start = monthStart(today, -(months - 1)).toISOString().slice(0, 10);
    const currentMonth = monthStart(today, 0).toISOString().slice(0, 10);

    const [summary, windowSpend, monthSpend, budgets, receipts, categories, profile] =
      await Promise.all([
        db.rpc('get_summary', { p_from: start, p_to: end }),
        db.rpc('get_spending_by_category', { p_from: start, p_to: end, p_type: 'expense' }),
        db.rpc('get_spending_by_category', {
          p_from: currentMonth,
          p_to: end,
          p_type: 'expense',
        }),
        db.from('budgets').select('category_id,limit_amount').eq('month', currentMonth).is(
          'deleted_at',
          null,
        ),
        db.from('receipts')
          .select('merchant,transactions(amount,deleted_at)')
          .not('merchant', 'is', null)
          .is('deleted_at', null)
          .gte('created_at', `${start}T00:00:00Z`),
        db.from('categories').select('id,name').eq('type', 'expense').is('deleted_at', null),
        db.from('profiles').select('currency').maybeSingle(),
      ]);

    for (const result of [summary, windowSpend, monthSpend, budgets, receipts, categories, profile]) {
      if (result.error) throw new HttpError(500, 'internal', result.error.message);
    }

    const totals = (summary.data ?? [])[0] as Totals | undefined;
    const income = Number(totals?.total_income ?? 0);
    const expense = Number(totals?.total_expense ?? 0);
    if (!(expense > 0)) {
      return json({ suggestions: [], reason: 'insufficient_data' });
    }

    const windowByCategory = spendMap(windowSpend.data);
    const monthByCategory = spendMap(monthSpend.data);
    const budgetByCategory = new Map<string | null, number>();
    for (const row of budgets.data ?? []) {
      budgetByCategory.set(row.category_id ?? null, Number(row.limit_amount));
    }

    const categoryRows = (categories.data ?? []) as CategoryRow[];
    const monthlySpendTotal = expense / months;

    const input = {
      currency: (profile.data as { currency?: string } | null)?.currency ?? null,
      months,
      monthly_income: round(income / months, 2),
      monthly_expense: round(monthlySpendTotal, 2),
      categories: categoryRows.map((category) => ({
        id: category.id,
        name: category.name,
        monthly_average: round((windowByCategory.get(category.id) ?? 0) / months, 2),
        budget_limit: budgetByCategory.get(category.id) ?? null,
        budget_spent: round(monthByCategory.get(category.id) ?? 0, 2),
      })),
      top_merchants: topMerchants(receipts.data ?? [], months),
    };

    const extracted = await suggestSavings(input, config);

    // Clamp each suggestion to what the category actually costs per month.
    const capFor = (categoryId: string | null): number =>
      categoryId === null
        ? monthlySpendTotal
        : (windowByCategory.get(categoryId) ?? 0) / months;

    const suggestions = sanitizeSuggestions(
      extracted,
      new Set(categoryRows.map((category) => category.id)),
      capFor,
    );

    const { data, error } = await db.rpc('replace_savings_suggestions', { p_items: suggestions });
    if (error) {
      if (error.message.includes('generation_busy')) {
        throw new HttpError(409, 'generation_busy', 'savings are already being generated');
      }
      throw new HttpError(500, 'internal', error.message);
    }

    return json({ suggestions: data ?? [] });
  } catch (error) {
    return errorResponse(error);
  }
});

function parseMonths(raw: unknown): number {
  if (raw === undefined || raw === null) return DEFAULT_MONTHS;
  if (typeof raw !== 'number' || !Number.isFinite(raw)) {
    throw new HttpError(400, 'invalid_request', 'months_back must be a number');
  }
  return Math.min(MAX_MONTHS, Math.max(1, Math.trunc(raw)));
}

function monthStart(date: Date, offset: number): Date {
  return new Date(Date.UTC(date.getUTCFullYear(), date.getUTCMonth() + offset, 1));
}

function spendMap(rows: unknown): Map<string, number> {
  const map = new Map<string, number>();
  for (const row of (rows ?? []) as { category_id: string | null; total: number | string }[]) {
    if (row.category_id) map.set(row.category_id, Number(row.total));
  }
  return map;
}

function topMerchants(rows: unknown[], months: number) {
  const totals = new Map<string, { count: number; total: number }>();
  for (const row of rows as {
    merchant: string;
    transactions: { amount: number | string; deleted_at: string | null } | null;
  }[]) {
    if (!row.transactions || row.transactions.deleted_at) continue;
    const merchant = row.merchant.trim();
    if (!merchant) continue;
    const entry = totals.get(merchant) ?? { count: 0, total: 0 };
    entry.count += 1;
    entry.total += Number(row.transactions.amount);
    totals.set(merchant, entry);
  }
  return [...totals.entries()]
    .sort((a, b) => b[1].total - a[1].total)
    .slice(0, 10)
    .map(([merchant, entry]) => ({
      merchant,
      count: entry.count,
      monthly_average: round(entry.total / months, 2),
    }));
}
