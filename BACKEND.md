# SpendWise Finance: Database and Backend Design

Flutter app · Supabase (Postgres, Auth, Storage, Edge Functions) · Drift (local storage)

Scope: database, authentication, CRUD operations and backend API.

## 1. Overview

SpendWise Finance is an offline-first personal finance app. Every write goes to the local Drift database first and is synced to Supabase when a connection is available. Supabase provides Postgres (data), Auth (users), Storage (receipt images), the auto-generated REST API (PostgREST) and Edge Functions (AI features).

| Layer | Technology | Role |
| :-- | :-- | :-- |
| Backend and API | Supabase (PostgREST, RPC, Edge Functions) | Source of truth, auth, file storage, AI calls |
| Local storage | Drift (SQLite) | Offline reads and writes, sync queue |
| Client | Flutter with `supabase_flutter` | UI, repositories, sync engine |

## 2. Tables mapped to features

| # | Table | Feature(s) it supports |
| :-- | :-- | :-- |
| 1 | `profiles` | Authentication and user settings, price tag in work hours |
| 2 | `categories` | Categorise transactions (predefined and custom) |
| 3 | `transactions` | Record income and expenses, view history, dashboard |
| 4 | `budgets` | Set budgets |
| 5 | `receipts` | Camera for receipts |
| 6 | `receipt_items` | Receipt intelligence |
| 7 | `savings_suggestions` | Savings guidance |

The dashboard and the work-hours price tag need no tables of their own. They are computed from existing data (RPC functions on the server, Drift queries and Dart calculations on the device).

## 3. Entity relationships

- `auth.users` 1 to 1 `profiles`
- `profiles` 1 to many `categories` (custom categories only; predefined ones have `user_id = NULL`)
- `profiles` 1 to many `transactions`, `budgets`, `receipts`, `savings_suggestions`
- `categories` 0..1 to many `transactions` (category is optional)
- `categories` 0..1 to many `budgets` (`NULL` means the overall monthly budget)
- `categories` 0..1 to many `receipt_items` and `savings_suggestions`
- `transactions` 0..1 to many `receipts` (a receipt can be scanned before its transaction exists)
- `receipts` 1 to many `receipt_items` (cascade delete)

## 4. Table schemas (Postgres)

All syncable tables carry `created_at` and `updated_at` (timestamptz) for last-write-wins sync; all except `profiles` also carry `deleted_at` for soft deletes (`profiles` is removed through the `auth.users` cascade). Primary keys are UUIDs generated on the client so offline inserts never clash.

### 4.1 profiles

| Column | Type | Notes |
| :-- | :-- | :-- |
| `id` | uuid PK | FK to `auth.users.id` |
| `display_name` | text |  |
| `currency` | text | e.g. `MYR` |
| `hourly_wage` | numeric | Used for the work-hours price tag |
| `created_at`, `updated_at` | timestamptz |  |

### 4.2 categories

| Column | Type | Notes |
| :-- | :-- | :-- |
| `id` | uuid PK |  |
| `user_id` | uuid, nullable | `NULL` = predefined; otherwise a custom category |
| `name` | text |  |
| `type` | text | `income` / `expense` |
| `icon`, `color` | text | UI display |
| `created_at`, `updated_at`, `deleted_at` | timestamptz |  |

### 4.3 transactions

| Column | Type | Notes |
| :-- | :-- | :-- |
| `id` | uuid PK | Client-generated |
| `user_id` | uuid | FK to `profiles` |
| `type` | text | `income` / `expense` |
| `amount` | numeric(12,2) | Always positive; `type` sets the sign. CHECK `amount > 0` |
| `transaction_date` | date |  |
| `category_id` | uuid, nullable | FK to `categories` |
| `note` | text | At most 500 characters; trimmed in the app and length-checked by the app and a DB CHECK |
| `created_at`, `updated_at`, `deleted_at` | timestamptz |  |

Indexes: `(user_id, transaction_date DESC)`, `(user_id, category_id)`, `(user_id, type)`. For note search use `ILIKE` or a full-text index.

### 4.4 budgets

| Column | Type | Notes |
| :-- | :-- | :-- |
| `id` | uuid PK |  |
| `user_id` | uuid |  |
| `category_id` | uuid, nullable | `NULL` = overall monthly budget |
| `month` | date | First day of the month, e.g. `2026-12-01` |
| `limit_amount` | numeric(12,2) |  |
| `alert_threshold` | int | Percent at which to warn (default 80) |
| `created_at`, `updated_at`, `deleted_at` | timestamptz |  |

Constraint: `UNIQUE (user_id, category_id, month) NULLS NOT DISTINCT` as a partial index over live rows (`WHERE deleted_at IS NULL`), so a soft-deleted budget does not block re-creating the same month/category. The remaining amount is never stored; it is computed as `limit_amount - SUM(expenses)`.

### 4.5 receipts

| Column                                   | Type           | Notes |
| :---------------------------------------- | :-------------- | :-------------------------------------- |
| `id`                                     | uuid PK        |  |
| `user_id`                                | uuid           |  |
| `transaction_id`                         | uuid, nullable | FK to `transactions` |
| `storage_path`                           | text, nullable | Path in Supabase Storage; `NULL` until the image is uploaded |
| `merchant`                               | text, nullable | Filled by AI or corrected by the user  |
| `extracted_date`                         | date, nullable | Filled by AI or corrected by the user  |
| `extracted_total`                        | numeric, nullable | Filled by AI or corrected by the user |
| `ocr_status`                             | text           | `none` / `pending` / `done` / `failed` |
| `created_at`, `updated_at`, `deleted_at` | timestamptz    |                                        |

### 4.6 receipt\_items

| Column | Type | Notes |
| :-- | :-- | :-- |
| `id` | uuid PK |  |
| `receipt_id` | uuid | FK to `receipts`, ON DELETE CASCADE |
| `name` | text |  |
| `quantity` | numeric(12,4) | Fractional (weights); `NULL` or > 0 |
| `price` | numeric(12,2) |  |
| `category_id` | uuid, nullable | AI auto-categorisation result |
| `created_at`, `updated_at`, `deleted_at` | timestamptz |  |

This table has no `user_id`; RLS checks ownership through the parent receipt.

### 4.7 savings\_suggestions

| Column | Type | Notes                           |
| :-- | :-- | :------------------------------- |
| `id` | uuid PK |                                 |
| `user_id` | uuid |                                 |
| `title`, `description` | text |                                 |
| `suggestion_type` | text | `alternative` / `other`         |
| `category_id` | uuid, nullable |                                 |
| `estimated_saving` | numeric(12,2) | Potential saving per method     |
| `period` | text | `monthly` / `yearly`            |
| `status` | text | `new` / `dismissed` / `applied` |
| `created_at`, `updated_at`, `deleted_at` | timestamptz |                                 |

## 5. Local storage (Drift)

| Table | Stored locally | Offline capability |
| :-- | :-- | :-- |
| `transactions` | Fully | Read, create, edit, delete |
| `categories` | Fully | Read all; create and edit custom |
| `budgets` | Fully | Read, create, edit |
| `profiles` | Current user only | Read, edit |
| `receipts` | Metadata and image file | Capture, view, attach |
| `receipt_items` | Cache | Read, create, edit, delete (created by AI online or manual entry) |
| `savings_suggestions` | Cache | Read, create, edit, delete; dismiss or apply syncs later |

Extra local-only columns and tables:

| Item | Purpose |
| :-- | :-- |
| `sync_status` (every syncable table) | `pending` / `synced` / `failed` |
| `local_path` (`receipts`) | Image path on the device until it is uploaded |
| `sync_metadata` table | Stores `last_pulled_at` per table for incremental pulls |

Not stored: dashboard totals, remaining budget and work-hours prices (all computed on demand), passwords (Supabase only; `supabase_flutter` persists the session token so the user can reopen the app offline), and other users' data.

Money: use `numeric` in Postgres and integer cents (or `Decimal`) in Drift. Never use floating point for money. `receipt_items.quantity` is the one deliberate exception: it is a physical measure stored as `numeric(12,4)` and `real` locally.

## 6. CRUD operations

Conventions that apply to every table:

- `id` is a client-generated uuid v4, passed on every create.
- `user_id` is never passed from the UI. The repository fills it from `auth.uid()` and RLS enforces it.
- `created_at` is set on insert; `updated_at` is overwritten by the server trigger with `clock_timestamp()` on every insert/update (`20261216091000_server_updated_at.sql`).
- Deletes are soft (`deleted_at = now()`); reads always filter `deleted_at IS NULL`.
- Local writes go to Drift first with `sync_status = 'pending'`.
- `?` marks an optional parameter.

### 6.1 profiles

| Op | Function | Parameters | Notes |
| :-- | :-- | :-- | :-- |
| Create | `createProfile` | `id`, `display_name?`, `currency`, `hourly_wage?` | Preferably a DB trigger on `auth.users` insert; client fallback on first login |
| Read | `getMyProfile` | none |  |
| Update | `updateProfile` | `display_name?`, `currency?`, `hourly_wage?` | Partial update |
| Delete | `deleteAccount` | none | Edge Function with the service role; cascades to all user data |

### 6.2 categories

| Op | Function | Parameters | Notes |
| :-- | :-- | :-- | :-- |
| Create | `createCategory` | `id`, `name`, `type`, `icon?`, `color?` | Custom only |
| Read | `getCategories` | `type?` | Predefined plus the user's custom ones |
| Read | `getCategoryById` | `id` |  |
| Update | `updateCategory` | `id`, `name?`, `type?`, `icon?`, `color?` | Rejected for predefined rows |
| Delete | `deleteCategory` | `id`, `reassign_to_id?` | Custom only; transactions move to `reassign_to_id` or `NULL`; the category's budgets are deleted |

### 6.3 transactions

| Op | Function | Parameters | Notes |
| :-- | :-- | :-- | :-- |
| Create | `createTransaction` | `id`, `type`, `amount`, `transaction_date`, `category_id?`, `note?` | Budget check is deferred (see §10 item 8) |
| Read | `getTransactions` | `date_from?`, `date_to?`, `category_id?`, `type?`, `search_note?`, `limit`, `offset`, `sort` | History and filters |
| Read | `getTransactionById` | `id` |  |
| Read | `getSummary` | `date_from`, `date_to` | `total_income`, `total_expense`, `balance` |
| Read | `getSpendingByCategory` | `date_from`, `date_to`, `type` | For charts |
| Read | `getMonthlyTotals` | `months_back` | Income vs. expense per month |
| Update | `updateTransaction` | `id`, `type?`, `amount?`, `transaction_date?`, `category_id?`, `note?` | Pass `null` to clear the category; budget re-check is deferred (§10 item 8) |
| Delete | `deleteTransaction` | `id` | Soft delete; linked receipts and their items are deleted too (one RPC, §7.4) |

### 6.4 budgets

| Op | Function | Parameters | Notes |
| :-- | :-- | :-- | :-- |
| Create | `createBudget` | `id`, `category_id?`, `month`, `limit_amount`, `alert_threshold` | Reject duplicates |
| Read | `getBudgets` | `month` |  |
| Read | `getBudgetProgress` | `month` | Each budget with `spent`, `remaining`, `percent_used` |
| Update | `updateBudget` | `id`, `limit_amount?`, `alert_threshold?` | `category_id` and `month` are immutable |
| Delete | `deleteBudget` | `id` |  |
| Extra | `copyBudgets` | `from_month`, `to_month` | Optional convenience |

### 6.5 receipts

| Op | Function | Parameters | Notes |
| :-- | :-- | :-- | :-- |
| Create | `captureReceipt` | `id`, `local_path`, `transaction_id?` | Offline-safe; `ocr_status = 'none'` |
| Create | `uploadReceiptImage` | `id`, `local_path` | Uploads to Storage, then sets `storage_path` |
| Read | `getReceiptsByTransaction` | `transaction_id` |  |
| Read | `getReceiptImageUrl` | `storage_path`, `expires_in` | Signed URL; prefer `local_path` when present |
| Read | `getPendingOcrReceipts` | none | For retry when back online |
| Update | `attachReceipt` | `id`, `transaction_id` | Pass `null` to detach |
| Update | `updateOcrResult` | `id`, `ocr_status`, `merchant?`, `extracted_date?`, `extracted_total?` | AI step or user correction |
| Delete | `deleteReceipt` | `id` | Row, Storage object and local file; cascades to items (one RPC, §7.6) |

### 6.6 receipt\_items

| Op | Function | Parameters | Notes |
| :-- | :-- | :-- | :-- |
| Create | `createReceiptItems` | `receipt_id`, `items[]` of `{id, name, quantity?, price, category_id?}` | Bulk insert from AI or manual |
| Read | `getItemsByReceipt` | `receipt_id` |  |
| Update | `updateReceiptItem` | `id`, `name?`, `quantity?`, `price?`, `category_id?` | User correction |
| Delete | `deleteReceiptItem` | `id` |  |

### 6.7 savings\_suggestions

| Op | Function | Parameters | Notes |
| :-- | :-- | :-- | :-- |
| Create | `createSuggestions` | `items[]` of `{id, title, description, suggestion_type, category_id?, estimated_saving, period}` | Written by an Edge Function |
| Read | `getSuggestions` | `status?`, `limit?` | Default `status = 'new'` |
| Update | `updateSuggestionStatus` | `id`, `status` | The only user-driven edit |
| Delete | `deleteSuggestion` / `clearSuggestions` | `id` / `status?` | Housekeeping before a new batch |

## 7. API endpoints (Supabase)

Base URL: `https://<project-ref>.supabase.co`

Required headers on every request:

| Header | Value |
| :-- | :-- |
| `apikey` | The project's anon (public) key |
| `Authorization` | `Bearer <user access_token>` (the anon key when signed out) |
| `Content-Type` | `application/json` |
| `Prefer` | `return=representation` to get the row back; `resolution=merge-duplicates` for upserts |

In Flutter, `supabase_flutter` adds these headers automatically. The Dart column below shows the equivalent SDK call. `{x}` marks a path or query value. The Flutter repositories are local-first: reads come from Drift and do not call the REST read endpoints in §7.2–7.8. The client uses sync pull/push (§7.9), row writes/upserts, delete RPCs, and the Edge Functions; the read endpoints and read RPCs remain available to the Edge Functions and other server-side callers.

### 7.1 Authentication (`/auth/v1`)

| Action | Method and endpoint | Body | Dart |
| :-- | :-- | :-- | :-- |
| Sign up | `POST /auth/v1/signup` | `email`, `password`, `data?` | `auth.signUp()` |
| Sign in | `POST /auth/v1/token?grant_type=password` | `email`, `password` | `auth.signInWithPassword()` |
| Refresh session | `POST /auth/v1/token?grant_type=refresh_token` | `refresh_token` | Automatic |
| Get current user | `GET /auth/v1/user` | none | `auth.currentUser` |
| Update user | `PUT /auth/v1/user` | `email?`, `password?`, `data?` | `auth.updateUser()` |
| Reset password | `POST /auth/v1/recover` | `email` | `auth.resetPasswordForEmail()` |
| Sign out | `POST /auth/v1/logout` | none | `auth.signOut()` |

### 7.2 profiles

| Function | Method and endpoint | Body or params |
| :-- | :-- | :-- |
| `getMyProfile` | `GET /rest/v1/profiles?id=eq.{uid}&select=*` | none |
| `createProfile` (fallback) | `POST /rest/v1/profiles` | `id`, `display_name`, `currency`, `hourly_wage` |
| `updateProfile` | `PATCH /rest/v1/profiles?id=eq.{uid}` | Changed fields plus `updated_at` |
| `deleteAccount` | `POST /functions/v1/delete-account` | none |

### 7.3 categories

| Function | Method and endpoint | Body or params |
| :-- | :-- | :-- |
| `getCategories` | `GET /rest/v1/categories?deleted_at=is.null&type=eq.{type}&order=name.asc` | `type` optional |
| `getCategoryById` | `GET /rest/v1/categories?id=eq.{id}` | none |
| `createCategory` | `POST /rest/v1/categories` | `id`, `name`, `type`, `icon`, `color` |
| `updateCategory` | `PATCH /rest/v1/categories?id=eq.{id}` | Changed fields plus `updated_at` |
| `deleteCategory` | `POST /rest/v1/rpc/delete_category` | `p_id`, `p_reassign_to` (nullable) |

`delete_category` runs in one transaction: it reassigns or clears `category_id` on transactions, deletes the category's budgets and soft-deletes the category.

### 7.4 transactions

| Function | Method and endpoint | Body or params |
| :-- | :-- | :-- |
| `getTransactions` | `GET /rest/v1/transactions?deleted_at=is.null&transaction_date=gte.{from}&transaction_date=lte.{to}&category_id=eq.{id}&type=eq.{type}&note=ilike.*{q}*&order=transaction_date.desc&limit={n}&offset={o}` | All filters optional |
| `getTransactionById` | `GET /rest/v1/transactions?id=eq.{id}` | none |
| `createTransaction` | `POST /rest/v1/transactions` | `id`, `type`, `amount`, `transaction_date`, `category_id`, `note` |
| `updateTransaction` | `PATCH /rest/v1/transactions?id=eq.{id}` | Changed fields plus `updated_at` |
| `deleteTransaction` | `POST /rest/v1/rpc/delete_transaction` | `p_id`; soft-deletes the transaction, its receipts and their items in one transaction; returns `receipt_id`, `storage_path` per cascaded receipt so the client can delete Storage objects |
| `getSummary` | `POST /rest/v1/rpc/get_summary` | `p_from`, `p_to` |
| `getSpendingByCategory` | `POST /rest/v1/rpc/get_spending_by_category` | `p_from`, `p_to`, `p_type` |
| `getMonthlyTotals` | `POST /rest/v1/rpc/get_monthly_totals` | `p_months_back` |

### 7.5 budgets

| Function | Method and endpoint | Body or params |
| :-- | :-- | :-- |
| `getBudgets` | `GET /rest/v1/budgets?month=eq.{yyyy-mm-01}&deleted_at=is.null` | none |
| `createBudget` | `POST /rest/v1/budgets` | `id`, `category_id`, `month`, `limit_amount`, `alert_threshold` |
| `updateBudget` | `PATCH /rest/v1/budgets?id=eq.{id}` | `limit_amount`, `alert_threshold`, `updated_at` |
| `deleteBudget` | `PATCH /rest/v1/budgets?id=eq.{id}` | `deleted_at`, `updated_at` |
| `getBudgetProgress` | `POST /rest/v1/rpc/get_budget_progress` | `p_month` |
| `copyBudgets` | `POST /rest/v1/rpc/copy_budgets` | `p_from_month`, `p_to_month` |

### 7.6 receipts (database, Storage and Edge Function)

| Function | Method and endpoint | Body or params |
| :-- | :-- | :-- |
| `captureReceipt` | `POST /rest/v1/receipts` | `id`, `transaction_id`, `ocr_status = 'none'` |
| `uploadReceiptImage` | `POST /storage/v1/object/receipts/{user_id}/{receipt_id}.jpg` | Binary image; header `Content-Type: image/jpeg`, `x-upsert: true` |
| (after upload) | `PATCH /rest/v1/receipts?id=eq.{id}` | `storage_path` |
| `getReceiptsByTransaction` | `GET /rest/v1/receipts?transaction_id=eq.{id}&deleted_at=is.null` | none |
| `getReceiptImageUrl` | `POST /storage/v1/object/sign/receipts/{path}` | `expiresIn` (seconds) |
| `getPendingOcrReceipts` | `GET /rest/v1/receipts?ocr_status=eq.pending&deleted_at=is.null` | none |
| `attachReceipt` | `PATCH /rest/v1/receipts?id=eq.{id}` | `transaction_id` (or `null`) |
| Run receipt intelligence | `POST /functions/v1/process-receipt` | `receipt_id` |
| (inside `process-receipt`) | `POST /rest/v1/rpc/apply_receipt_extraction` | `p_receipt_id`, `p_merchant`, `p_date`, `p_total`, `p_items` |
| `updateOcrResult` | `PATCH /rest/v1/receipts?id=eq.{id}` | `ocr_status`, `merchant`, `extracted_date`, `extracted_total` |
| `deleteReceipt` (file) | `DELETE /storage/v1/object/receipts/{path}` | none |
| `deleteReceipt` (row) | `POST /rest/v1/rpc/delete_receipt` | `p_id`; soft-deletes the receipt and its items |

Deletes that span tables are RPCs rather than `PATCH`, because foreign key `on delete cascade` / `on delete set null` actions never fire for soft deletes. `delete_receipt` removes the receipt's items; `delete_transaction` removes its receipts and those receipts' items and hands back the Storage paths for cleanup.

The `process-receipt` Edge Function downloads the image, calls the AI model, writes `merchant`, `extracted_date`, `extracted_total` and the `receipt_items` rows, then sets `ocr_status = 'done'` (or `'failed'`). Keep the AI API key in Edge Function secrets, never in the app. The `receipts` Storage bucket must be private, with a policy allowing access only to paths that start with the user's own id.

`apply_receipt_extraction` takes a per-receipt advisory lock, soft-deletes the previous items, inserts the new batch and updates the receipt in one transaction, returning `{receipt, items}`. A concurrent run returns 409 `receipt_busy`. Invalid line items are dropped, not repaired; extraction failures set `ocr_status = 'failed'`, keep the last good extraction and still return 200. A 500 means the provider or Storage failed; the row is left untouched or `pending`.

### 7.7 receipt\_items

| Function | Method and endpoint | Body or params |
| :-- | :-- | :-- |
| `getItemsByReceipt` | `GET /rest/v1/receipt_items?receipt_id=eq.{id}&deleted_at=is.null` | none |
| `createReceiptItems` | `POST /rest/v1/receipt_items` | Array of `{id, receipt_id, name, quantity, price, category_id}` |
| `updateReceiptItem` | `PATCH /rest/v1/receipt_items?id=eq.{id}` | Changed fields plus `updated_at` |
| `deleteReceiptItem` | `PATCH /rest/v1/receipt_items?id=eq.{id}` | `deleted_at`, `updated_at` |

### 7.8 savings\_suggestions

| Function | Method and endpoint | Body or params |
| :-- | :-- | :-- |
| Generate (`createSuggestions`) | `POST /functions/v1/generate-savings` | Optional `months_back` (default 3, clamped 1–24) |
| (inside `generate-savings`) | `POST /rest/v1/rpc/replace_savings_suggestions` | `p_items`; replaces the `new` batch, leaves `dismissed`/`applied` |
| `getSuggestions` | `GET /rest/v1/savings_suggestions?status=eq.new&deleted_at=is.null&order=estimated_saving.desc&limit={n}` | `status`, `limit` optional |
| `updateSuggestionStatus` | `PATCH /rest/v1/savings_suggestions?id=eq.{id}` | `status`, `updated_at` |
| `deleteSuggestion` | `PATCH /rest/v1/savings_suggestions?id=eq.{id}` | `deleted_at`, `updated_at` |
| `clearSuggestions` | `PATCH /rest/v1/savings_suggestions?status=eq.{status}` | `deleted_at`, `updated_at` |

### 7.9 Sync endpoints (all syncable tables)

| Function | Method and endpoint | Notes |
| :-- | :-- | :-- |
| `pullChanges` | `GET /rest/v1/{table}?updated_at=gte.{cursor-5s}&order=updated_at.asc,id.asc&limit=1000` then keyset `or=(updated_at.gt.{lastTs},and(updated_at.eq.{lastTs},id.gt.{lastId}))` | Includes soft-deleted rows so deletions propagate. Keyset (not offset) paging; 5 s overlap on the cursor covers late-committing transactions. Page until fewer than 1000 rows return, writing the max `updated_at` per table to `sync_metadata` in the same transaction as the rows. Apply a pulled row only if the local copy is not `pending`. |
| `pushPending` | `POST /rest/v1/{table}?on_conflict=id` with `Prefer: resolution=merge-duplicates` | Body is an array of up to 500 local rows selected with `sync_status = 'pending'` (soft deletes included; `sync_status` is local-only and is not sent), returned with `.select()` so server `updated_at` values land locally. On success mark them `synced`; on a non-retryable 4xx mark `failed` and continue; offline/5xx stay `pending` and stop the cycle; `AuthFailure` stops everything. |

### 7.10 Server-side functions to create

| Name | Type | Inputs | Returns |
| :-- | :-- | :-- | :-- |
| `get_summary` | RPC | `p_from`, `p_to` | `total_income`, `total_expense`, `balance` |
| `get_spending_by_category` | RPC | `p_from`, `p_to`, `p_type` | Rows of `category_id`, `total` |
| `get_monthly_totals` | RPC | `p_months_back` | Rows of `month`, `income`, `expense` |
| `get_budget_progress` | RPC | `p_month` | Rows of `budget_id`, `limit_amount`, `spent`, `remaining`, `percent_used` |
| `copy_budgets` | RPC | `p_from_month`, `p_to_month` | Count of copied rows |
| `delete_category` | RPC | `p_id`, `p_reassign_to` | none |
| `delete_transaction` | RPC | `p_id` | Rows of `receipt_id`, `storage_path` for the cascaded receipts |
| `delete_receipt` | RPC | `p_id` | none |
| `apply_receipt_extraction` | RPC | `p_receipt_id`, `p_merchant`, `p_date`, `p_total`, `p_items` | `{receipt, items}`; advisory-locked, raises `not_found` / `receipt_busy` |
| `replace_savings_suggestions` | RPC | `p_items` | Inserted rows; raises `not_found` / `generation_busy` |
| `process-receipt` | Edge Function | `receipt_id` | Updated receipt and items |
| `generate-savings` | Edge Function | `months_back?` | Inserted suggestions |
| `delete-account` | Edge Function | none | none |

RPC functions should be `SECURITY INVOKER` so RLS still applies, and should filter by `auth.uid()`.

`apply_receipt_extraction` and `replace_savings_suggestions` are called by the Edge Functions, never by the Flutter client. Called directly, PostgREST maps the raised SQLSTATE itself — `P0002` (`not_found`) as 500 and `P0001` (the busy errors) as 400 — so the `404`/`409` responses come from the Edge Function mapping the error object, not from the RPC.

Every function in `public` has `EXECUTE` for `authenticated` and `service_role` only. Postgres grants `EXECUTE` on a new function to `PUBLIC`, and Supabase's stock default privileges add `anon` on top; `REVOKE ... FROM public` alone does not remove the `anon` grant, because that one was attached by default privileges at `CREATE FUNCTION` time. `20261216090000_function_execute_grants.sql` fixes the existing set and fails loudly if anything is still anon-reachable. `ALTER DEFAULT PRIVILEGES` cannot remove the built-in `PUBLIC` grant, so a new function is anon-reachable until it explicitly revokes from `public, anon`.

### 7.11 Common error handling

| Status | Meaning | Client action |
| :-- | :-- | :-- |
| 400 | Validation or constraint failure (e.g. `amount <= 0`) | Show a message; do not retry |
| 401 | Expired or invalid token | Refresh the session; otherwise sign out |
| 403 | RLS denied | Treat as a bug; do not retry |
| 409 | Unique violation (e.g. duplicate budget) or a function already running (`receipt_busy` / `generation_busy`) | Show a message or update the existing row; retry the function later |
| 5xx or no network | Server or connectivity problem | Keep `sync_status = 'pending'` and retry with backoff |

## 8. Synchronisation strategy

1. Writes land in Drift with `sync_status = 'pending'` and a fresh `updated_at`. The server trigger (`20261216091000_server_updated_at.sql`) owns the authoritative `updated_at` via `clock_timestamp()`.
2. When online (and on sign-in or resume, after a 1–2 s write debounce, and on a 5-minute timer), push pending rows in batches of 500 table by table via upsert `.select()`, then pull per-table changes in the same FK order, looping until a page returns fewer than 1000 rows.
3. Conflicts use last-write-wins on the server `updated_at`. Pulled rows are applied unless the local copy is `pending`. Deletes are soft so they sync to other devices.
4. Sync order for foreign keys: `profiles`, `categories`, `transactions`, `budgets`, `receipts`, `receipt_items`, `savings_suggestions`.
5. Pull uses keyset pagination (`updated_at`, `id`) with a 5 s overlap on each table's `last_pulled_at` cursor; the cursor is written in the same transaction as the rows it covers and never moves backwards.
6. A non-retryable 4xx sets `sync_status = 'failed'` and continues; offline/5xx stays `pending` and stops the cycle; `AuthFailure` stops everything. Retries back off 2 s → 5 s → 15 s → 60 s → 5 min.
7. Receipt images upload separately after the push: receipts with `storage_path null`, `local_path not null`, `deleted_at null` call `ReceiptRepository.uploadReceiptImage`.
8. On sign-out, stop sync and wipe the Drift database (or key it by `user_id`).

## 9. Security (Row Level Security)

- Enable RLS on every table.
- Tables with `user_id`: policies for `SELECT`, `INSERT`, `UPDATE` and `DELETE` with `user_id = auth.uid()`.
- `categories`: also allow `SELECT` where `user_id IS NULL`; block writes to predefined rows.
- `receipt_items`: ownership checked through `receipts.user_id`.
- `profiles`: `id = auth.uid()`.
- Storage: private `receipts` bucket; allow access only when the first path segment equals `auth.uid()`.
- Never expose the service role key in the app. Only Edge Functions use it.

## 10. Implementation checklist

- ✅ 1. Create the tables, constraints and indexes; seed predefined categories with a SQL migration (`user_id = NULL`).
- ✅ 2. Add the trigger that creates a profile on sign-up.
- ✅ 3. Write the RLS policies and the Storage bucket policy.
- ✅ 4. Create the RPC functions and Edge Functions from section 7.10.
- ✅ 5. Mirror the tables in Drift with `sync_status` and the `sync_metadata` table.
- ✅ 6. Build the repository layer (local first, then sync) for each function in section 6.
- ✅ 7. Build the sync engine (push, pull, retry with backoff, cursor-based pull, `failed` state).
- ⏳ 8. Add the budget check after every transaction save, with a local notification (not implemented yet; deferred to a later backend stage).
- ⏳ 9. Later, optionally add a `recurring_transactions` table to make savings guidance easier (not implemented yet; deferred).
- ✅ 10. 18 migrations (was 17) exist, including `20261216091000_server_updated_at.sql` defining the `set_updated_at` trigger; run `npx supabase db reset` locally to verify them.
