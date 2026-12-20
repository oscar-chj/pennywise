# Pennywise frontend handoff

Audience: frontend/UI team building the Flutter app on top of the existing
backend, local database, repositories, and sync engine.

---

## 1. Status: backend is ready for UI work

The backend, local-first repository layer, and sync engine are implemented and
deployed. There is no remaining backend feature required before building the
UI.

Baseline commit: `12882ff feat(sync): implement sync engine` on
`feature/synchronization` (confirm your branch contains this commit or its
equivalent).

Already done:

- Postgres schema, constraints, indexes, seeded predefined categories
- Auth signup trigger that creates `profiles`
- Row Level Security (users only see/modify their own rows; predefined
categories are readable by all)
- RPC functions and three Edge Functions: `process-receipt`,
`generate-savings`, `delete-account`
- Drift local database mirrored to the server tables
- Repository layer for every feature
- Sync engine: local-first push/pull, soft deletes, retry/backoff, receipt image
upload follow-up
- 18 migrations applied to the deployed project, 0 pending

What frontend owns:

- Auth screens and session gate
- Home shell/navigation
- Dashboard, transactions, budgets, profile settings
- Receipt capture/processing UI and savings suggestions UI
- Local budget alerts and recurring transactions are **later backend stages**,
not part of this UI handoff

The current `lib/main.dart` is still the Flutter counter demo. Replace it.

---

## 2. Run the app

Requirements: Flutter SDK matching `pubspec.yaml` (`sdk: ^3.14.3`).

```powershell
flutter pub get
flutter analyze
flutter test
```

Run against the deployed project:

```powershell
flutter run `
  --dart-define=SUPABASE_URL=https://gimhzagdniwrvwpwxdjj.supabase.co `
  --dart-define=SUPABASE_ANON_KEY=<publishable-or-anon-key>
```

- `SUPABASE_ANON_KEY` accepts the project's publishable key or legacy anon key.
It is safe in a client app because RLS enforces access.
- **Never** put the service-role/secret key in the app, source, logs, or build
arguments.
- The key is not committed to the repo; the project owner must provide it
(or run `npx supabase projects api-keys --remote --reveal` themselves).
- `main.dart` throws a `StateError` if either define is missing. Keep that
guard.

### Local stack (optional, for development without touching production)

```powershell
npx supabase start
npx supabase db reset    # applies all 18 migrations + seed
npx supabase status      # prints local API URL and keys
npx supabase stop
```

Local API URL is normally `http://127.0.0.1:54321`; pass it as `SUPABASE_URL`.
The local `pgvector`/`vector` container can crash-loop on start because Docker
Desktop cannot reach its socket over IPv6. That does not block migrations,
PostgREST, auth, or functions; it is a Docker quirk, not a project bug.

The checked-in `README.md` is still the default Flutter template; use this
document and `BACKEND.md` for project-specific setup.

---

## 3. Architecture: how the UI talks to the backend

Create `AppServices` once at app startup and pass it down the widget tree:

```dart
await Supabase.initialize(url: url, publishableKey: anonKey);
final services = AppServices(
  db: AppDatabase(),
  client: Supabase.instance.client,
);
runApp(PennywiseApp(services: services));
```

`PennywiseApp` is the root widget to create when replacing the current counter
demo; the committed `lib/main.dart` still defines `MyApp` (§1).

`AppServices` (in `lib/services/app_services.dart`) owns and exposes:


| Member         | Type                    | Purpose                                          |
| :-------------- | :----------------------- | :------------------------------------------------ |
| `auth`         | `AuthRepository`        | sign in/up/out, current account, auth stream     |
| `profile`      | `ProfileRepository`     | profile read/update, delete account              |
| `categories`   | `CategoryRepository`    | predefined + custom categories                   |
| `transactions` | `TransactionRepository` | transactions, summaries, charts                  |
| `budgets`      | `BudgetRepository`      | budgets and progress                             |
| `receipts`     | `ReceiptRepository`     | receipt capture, upload, OCR                     |
| `receiptItems` | `ReceiptItemRepository` | receipt line items                               |
| `savings`      | `SavingsRepository`     | savings suggestions                              |
| `db`           | `AppDatabase`           | local Drift database (do not query from widgets) |
| `scheduler`    | `SyncScheduler`         | internal sync triggers                           |


Rules for the UI layer:

- **Use the repositories, not `SupabaseClient` directly.** Do not call
`client.from(...)`, PostgREST, RPCs, or Edge Functions from widgets. If a
screen needs a new operation, add it to the repository layer with tests.
- **Use the repositories, not Drift tables directly.** Widgets should never
import `app_database.dart` or build SQL. Screens need domain models, not
local sync columns.
- **Do not construct repositories per screen.** Share the single
`AppServices` instance.
- **Call `services.dispose()`** from the root widget's `State.dispose()`.
Construct `AppServices` only after `WidgetsFlutterBinding.ensureInitialized()`.
- The UI never sets `user_id`, `updated_at`, `sync_status`, or `deleted_at`.
Repositories and sync engine own those fields.

The app currently imports `package:material_ui/material_ui.dart` (and
`pubspec.yaml` declares the `material_ui` dependency). Keep that import style
unless the team deliberately migrates the Material setup.

`BACKEND.md` (share it with this file) has the full table schemas, endpoint
reference, RLS rules, and Edge Function contracts.

---

## 4. Authentication and session gating

`AuthRepository` in `lib/data/repositories/auth_repository.dart`:


| Call                                          | Notes                                                           |
| :--------------------------------------------- | :--------------------------------------------------------------- |
| `currentUser` / `currentUserId`               | `AuthAccount?` with `id` and nullable `email`                   |
| `authStateChanges`                            | `Stream<AuthAccount?>`, emits on sign-in/sign-out/token changes |
| `signUp(email:, password:, displayName:)`     | display name optional; passed as auth metadata                  |
| `signInWithPassword(email:, password:)`       | email/password sign in                                          |
| `resetPasswordForEmail(email)`                | sends password-reset email                                      |
| `updateUser(email:, password:, displayName:)` | all optional                                                    |
| `signOut()`                                   | signs out                                                       |


Session gate pattern:

1. Read `services.auth.currentUser` for the initial state.
2. Subscribe to `services.auth.authStateChanges`.
3. While unresolved show a splash/loading screen.
4. Signed out → auth screen. Signed in → home shell.

`AppServices` already subscribes to `authStateChanges` itself:

- sign-in starts the sync scheduler;
- sign-out stops it and wipes the local database;
- app resume triggers a sync while signed in.

Do not duplicate scheduler management in widgets. Signing out through
`services.auth.signOut()` is enough to trigger the wipe.

Important auth cases:

- **Email confirmation may be enabled** on the Supabase project. `signUp`
returns no error but also no session when confirmation is required. Detect
`currentUser == null` after sign-up and show a "check your email" message
rather than navigating into the app.
- **Profile bootstrap:** the database trigger creates the profile on sign-up.
After the first authenticated load, call `services.profile.getMyProfile()`
once to ensure the local copy exists; if the row is missing it has a fallback
create path.
- **Password reset:** `resetPasswordForEmail` currently sends the Supabase
reset email without a custom redirect/deep-link handler. For this stage,
show an "email sent" confirmation. A full reset-password screen requires
configuring Supabase Auth redirect URLs and extending the auth repository to
pass a `redirectTo`/handle the recovery session.
- **Account deletion:** `services.profile.deleteAccount()` calls the
`delete-account` Edge Function, wipes local data, and signs out. Treat it as
destructive and require a confirmation dialog.

---

## 5. Domain models and conventions

Models live in `lib/domain/models.dart`. The UI sees only these; sync metadata
is hidden.

- **Money is integer cents** everywhere: `amountCents`, `limitAmountCents`,
`spentCents`, `priceCents`, `estimatedSavingCents`,
`extractedTotalCents`, `hourlyWageCents`.
  - Format with the profile's `currency`.
  - Convert user input to integer cents before calling repositories. Helpers
  in `lib/core/codecs.dart`: `centsFrom`, `centsToJson`.
  - `Transaction.amountCents` is always positive; `Transaction.type`
  (`LedgerType.income` / `LedgerType.expense`) sets the sign.
- **Dates**
  - `transactionDate` and `extractedDate` are date-only values represented as
  UTC-midnight `DateTime`s by `parseDate`. `dateOnly` (also in
  `lib/core/codecs.dart`) formats a `DateTime` as a `yyyy-MM-dd` string for
  Drift and wire payloads; it does not return a `DateTime`.
  - `month` on budgets is always the first day of the month as UTC; use
  `monthStart(...)` / `monthKey(...)`. `BudgetRepository` rejects a non-first
  day with `ValidationFailure`.
  - `createdAt`/`updatedAt` are UTC timestamps; display in local time.
- **IDs**: generate client-side UUIDs with `newId()` from
`lib/core/codecs.dart` and pass `id:` on every create.
- **Partial updates**: repository update methods use
`Optional<T>` (`lib/core/optional.dart`):
`const Optional.absent()` means "leave unchanged"; `Optional.value(x)` means
change it. Pass `Optional.value(null)` to clear a nullable field
(`categoryId`, `note`, etc.).
- **Soft deletes**: never mutate `deletedAt` yourself. Call the repository's
delete method; all reads already filter deleted rows.
- **Predefined categories** have `userId == null` and are read-only. Attempts
to edit/delete them throw `ForbiddenFailure`.
- **Integers / doubles**: quantities on receipt items are `double?` with up to
4 decimal places; prices are integer cents.
- **Validation** lives in `lib/core/validate.dart` and mirrors DB constraints
(note ≤ 500 chars, positive amounts, budget alert threshold 1–100, etc.).
Let repositories validate; also validate in forms to show inline errors.

Enums: `LedgerType`, `OcrStatus`, `SuggestionType`, `SuggestionPeriod`,
`SuggestionStatus`, `TransactionSort`, `SyncStatus`. Note that
`SuggestionStatus.fresh` serializes to wire value `'new'`.

---

## 6. Repository reference

All methods are `Future`-based. They perform **local-first** work and then
attempt to push to the server when signed in. Read methods read from the local
database.

### 6.1 `ProfileRepository` — `services.profile`

- `Future<Profile?> getMyProfile()` — local first; if missing, fetches remote
and creates a default `MYR` profile if the server has none. Returns `null`
if offline and nothing local.
- `Future<Profile> createProfile({String? id, String? displayName, String currency = 'MYR', int? hourlyWageCents})`
— first-login fallback; normally the signup trigger creates the profile.
- `Future<Profile> updateProfile({Optional<String?> displayName, Optional<String?> currency, Optional<int?> hourlyWageCents})`
— partial update. Currency must be 3 uppercase letters; hourly wage is
non-negative cents (used for the work-hours price tag).
- `Future<void> deleteAccount()` — Edge Function + local wipe + sign-out.

### 6.2 `CategoryRepository` — `services.categories`

- `Future<List<Category>> getCategories({LedgerType? type})` — predefined plus
the signed-in user's custom categories, sorted by name.
- `Future<Category?> getCategoryById(String id)`
- `Future<Category> createCategory({required String id, required String name, required LedgerType type, String? icon, String? color})`
— custom only; name ≤ 60 chars; color `#RRGGBB`.
- `Future<Category> updateCategory({required String id, Optional<String> name, Optional<LedgerType> type, Optional<String?> icon, Optional<String?> color})`
- `Future<void> deleteCategory({required String id, String? reassignToId})`
— custom only. Reassigns transactions to `reassignToId` or clears their
category; deletes the category's budgets; clears receipt-item/suggestion
mentions. The server does the same in one RPC.

### 6.3 `TransactionRepository` — `services.transactions`

- `Future<Transaction> createTransaction({required String id, required LedgerType type, required int amountCents, required DateTime transactionDate, String? categoryId, String? note})`
- `Future<List<Transaction>> getTransactions({DateTime? dateFrom, DateTime? dateTo, String? categoryId, LedgerType? type, String? searchNote, int limit = 50, int offset = 0, TransactionSort sort = TransactionSort.dateDesc})`
— all filters optional; `searchNote` is a LIKE search on note.
- `Future<Transaction?> getTransactionById(String id)`
- `Future<Summary> getSummary({required DateTime dateFrom, required DateTime dateTo})`
— `totalIncomeCents`, `totalExpenseCents`, `balanceCents`.
- `Future<List<CategorySpending>> getSpendingByCategory({required DateTime dateFrom, required DateTime dateTo, LedgerType type = LedgerType.expense})`
— grouped by `categoryId`; `categoryId` can be `null` (uncategorised).
- `Future<List<MonthlyTotal>> getMonthlyTotals({int monthsBack = 6})`
— income and expense per month, ending with the current month.
- `Future<Transaction> updateTransaction({required String id, Optional<LedgerType> type, Optional<int> amountCents, Optional<DateTime> transactionDate, Optional<String?> categoryId, Optional<String?> note})`
— partial update.
- `Future<void> deleteTransaction(String id)`
— soft deletes the transaction and also soft-deletes linked receipts and
their items, and cleans up receipt files/Storage best-effort.

Dashboard tip: dashboard totals are computed from local data by these methods;
do not call a separate remote summary endpoint.

### 6.4 `BudgetRepository` — `services.budgets`

- `Future<Budget> createBudget({required String id, String? categoryId, required DateTime month, required int limitAmountCents, int alertThreshold = 80})`
— `categoryId == null` means overall monthly budget; `month` must be the
first day of the month; duplicate `(user, category, month)` throws
`ConflictFailure`.
- `Future<List<Budget>> getBudgets({required DateTime month})`
- `Future<List<BudgetProgress>> getBudgetProgress({required DateTime month})`
— each entry has `budget`, `spentCents`, `remainingCents`, `percentUsed`.
`spentCents` is local expenses for that category (or all expenses for null
category) in the month.
- `Future<Budget> updateBudget({required String id, Optional<int> limitAmountCents, Optional<int> alertThreshold})`
— category and month are immutable.
- `Future<void> deleteBudget(String id)`
- `Future<int> copyBudgets({required DateTime fromMonth, required DateTime toMonth})`
— copies each non-duplicate budget into the target month; returns count.

Budget alerts/local notifications are **not implemented yet** (next backend
stage). Do not build alert scheduling into widgets.

### 6.5 `ReceiptRepository` — `services.receipts`

Receipt images are stored locally; uploading is a separate step from creating
the receipt row.

- `Future<Receipt> captureReceipt({required String id, required String localPath, String? transactionId})`
— offline-safe; creates the row with `ocrStatus = none`, local path only.
- `Future<Receipt> uploadReceiptImage({required String id, required String localPath})`
— reads the file, uploads to the private `receipts` bucket at
`<uid>/<receipt-id>.jpg`, saves `storagePath`. Throws `ValidationFailure`
if the file is unreadable and offline failures propagate as `OfflineFailure`.
The sync engine also performs this follow-up automatically after pushing a
receipt with a local path and no storage path, so an explicit call is
optional (useful for immediate progress UI).
- `Future<List<Receipt>> getReceiptsByTransaction(String transactionId)`
- `Future<String> getReceiptImageUrl({required String storagePath, int expiresInSeconds = 3600})`
— signed Storage URL. Prefer `receipt.localPath` when present; only call this
for receipts with a `storagePath`.
- `Future<List<Receipt>> getPendingOcrReceipts()` — receipts with
`ocrStatus == pending`, oldest first.
- `Future<Receipt> attachReceipt({required String id, String? transactionId})`
— attach to a transaction or pass `null` to detach.
- `Future<Receipt> updateOcrResult({required String id, required OcrStatus ocrStatus, Optional<String?> merchant, Optional<DateTime?> extractedDate, Optional<int?> extractedTotalCents})`
— manual corrections or AI result.
- `Future<void> deleteReceipt(String id)` — soft deletes row and items, tries
to delete the Storage object and local file.
- `Future<Receipt> processReceipt(String id)` — invokes the `process-receipt`
Edge Function. **Requires network.** On success fetches the updated receipt
and items, updates the local DB, and returns the receipt. Read items with
`services.receiptItems.getItemsByReceipt(id)`.

### 6.6 `ReceiptItemRepository` — `services.receiptItems`

- `Future<List<ReceiptItem>> createReceiptItems({required String receiptId, required List<ReceiptItemDraft> items})`
— normally called by AI; UI can use it for manual item entry. Receipt must
exist locally. Name ≤ 120 chars; price non-negative; quantity null or > 0.
- `Future<List<ReceiptItem>> getItemsByReceipt(String receiptId)`
- `Future<ReceiptItem> updateReceiptItem({required String id, Optional<String> name, Optional<double?> quantity, Optional<int> priceCents, Optional<String?> categoryId})`
- `Future<void> deleteReceiptItem(String id)`

### 6.7 `SavingsRepository` — `services.savings`

- `Future<List<SavingsSuggestion>> generateSuggestions({int? monthsBack})`
— invokes the `generate-savings` Edge Function. **Requires network.**
Fetches the server's fresh batch, caches it locally as synced, then returns
local fresh suggestions. The repository does not clear previously cached local
fresh rows before returning; a subsequent sync pull applies the server's
soft-deletes for replaced suggestions. If the function returns
`insufficient_data`, the existing fresh suggestions remain.
- `Future<List<SavingsSuggestion>> getSuggestions({SuggestionStatus? status = SuggestionStatus.fresh, int? limit})`
— local read, sorted by highest estimated saving. Pass `status: null` for
all statuses.
- `Future<SavingsSuggestion> updateSuggestionStatus({required String id, required SuggestionStatus status})`
— dismiss/apply.
- `Future<void> deleteSuggestion(String id)`
- `Future<void> clearSuggestions({SuggestionStatus? status})` — clears one
status, or all when `status` is null.
- `Future<List<SavingsSuggestion>> createSuggestions(List<SavingsSuggestionDraft> items)`
— normally written by the Edge Function; UI usually should not need this.

---

## 7. Offline-first behavior and sync

Understanding this prevents UI bugs:

1. A write first updates the local Drift database with `sync_status = pending`.
2. If signed in, the repository immediately attempts a remote push.
   - **Offline / network / 5xx** failures are swallowed by the repository: the
    local write succeeded and stays pending. The sync scheduler retries later.
   - Other failures (validation, conflict, forbidden, auth, not found) are
   rethrown to the caller. The local row may already exist; handle the error
   message and let the UI refresh.
3. The sync scheduler runs automatically on sign-in, app resume, 1.5 seconds
 after writes, and every 5 minutes. Backoff is 2 s → 5 s → 15 s → 60 s → 5 min.
4. Sync pushes pending rows in foreign-key order and pulls remote changes by
 keyset pagination, using `updated_at` owned by the server.
5. Conflicts are last-write-wins on server time. Local pending edits are not
 overwritten by pulled rows.
6. Deletes are soft deletes and propagate to other devices.
7. Receipt images upload after push via the existing upload path.

What this means for widgets:

- Do **not** call a manual "push/sync" button; there is no public sync call
needed. Just write through repositories.
- Reads are local and fast; use a loading state only for the initial local
query, and show network-dependent actions (OCR, savings generation) as
loading states because those call Edge Functions.
- **There are no watch streams yet.** Repository reads are `Future`s and do not
emit when background sync or another screen changes data. Refresh the
screen after writes, on tab focus, on app resume, and via pull-to-refresh.
If live updates are needed, add `Stream`/watch methods to repositories with
tests; do not query Drift from widgets.
- `sync_status = 'failed'` rows are not surfaced by any repository API yet,
and there is no "retry failed" action yet. Treat as a later polish item.
- There is no connectivity detection/indicator yet; offline is inferred from
failed network calls.

---

## 8. Error handling

All repository failures extend `RepositoryFailure` in `lib/core/failures.dart`:


| Type                | Meaning                                          | UI handling                                                           |
| :------------------- | :------------------------------------------------ | :--------------------------------------------------------------------- |
| `ValidationFailure` | invalid input or DB check constraint             | show inline message; do not retry                                     |
| `AuthFailure`       | session missing/expired or bad credentials       | send to sign-in / refresh session                                     |
| `ForbiddenFailure`  | RLS denial or edit/delete of predefined category | hide/disable action; show message                                     |
| `ConflictFailure`   | duplicate (e.g. budget for same month/category)  | show message; refresh the list                                        |
| `NotFoundFailure`   | row missing/deleted                              | refresh screen                                                        |
| `OfflineFailure`    | network unavailable                              | for writes, local row is saved and pending; show subtle offline state |
| `ServerFailure`     | server/5xx or unmapped Edge Function failure     | show retryable message                                                |
| `UnexpectedFailure` | unmapped error                                   | generic message; log for debugging                                    |


Catch `RepositoryFailure` and show `failure.message`. Do not parse raw
Supabase exceptions in widgets.

Known gap: HTTP 409 from an Edge Function (`receipt_busy` /
`generation_busy` busy errors) currently maps to `ServerFailure`, not
`ConflictFailure`. Treat it as retry-later for now; fixing it belongs in
`lib/core/failures.dart` (shared backend layer).

---

## 9. Security and backend boundaries

- Every table has RLS; the server identifies the user from the auth token.
Never pass `user_id` from the UI. Repositories fill it from the session.
- Never hardcode the service-role key or read
`supabase/functions/.env.local`.
- The `receipts` Storage bucket is private. Always use a signed URL or a local
file; never construct a public URL.
- Do not edit `supabase/migrations/`, `supabase/functions/`, or
`lib/data/remote/` for UI work. If the UI needs a new backend operation,
coordinate with the backend owner.
- Future migration rule (if backend work resumes): new `public` functions are
anon-executable by Supabase default privileges and must explicitly
`revoke execute ... from public, anon`. Do not use `ALTER DEFAULT PRIVILEGES` as a fix.
- Production project: `spendwise` (`gimhzagdniwrvwpwxdjj`), 18 migrations
applied. Do not run destructive commands against production casually.
Prefer the local stack for integration testing.

---

## 10. Suggested first UI slice

Matches the agreed next stage in `HANDOFF.md`:

1. **Auth gate + auth screens** (sign in, sign up, reset email, sign out).
2. **Home shell** with Dashboard / Transactions / Budgets / Profile.
 Receipts and Savings can be placeholders initially.
3. **Transactions**: list, create, edit, soft-delete, category picker,
 pull-to-refresh.
4. **Dashboard**: current-month summary, spending by category, monthly totals.
5. **Budgets**: current-month progress and basic CRUD.
6. **Profile/settings**: display name, currency, hourly wage, sign out.

Coordinates with the models and methods in §6. Keep the first slice focused;
OCR processing, savings generation, local budget notifications, and recurring
transactions can follow.

Testing expectations:

- `flutter analyze` clean.
- Existing `flutter test` suite passes; add widget tests for auth gating,
transaction form validation, amount-to-cents conversion, and list refresh.
- `test/sync_integration_test.dart` is skipped unless Supabase defines are
passed; do not make normal widget tests depend on a live backend.
- Test against the remote project with a throwaway/confirmed test user and
clean up any test rows; production currently has no real user data.

---

## 11. Known limitations / deferred

- No connectivity detection or sync-status UI yet.
- Repository reads are Futures, not streams (see §7).
- HTTP 409 from Edge Functions maps to `ServerFailure`.
- Sub-5-second commit-order window in pull; upserts make re-fetch safe.
- No budget check/local notifications yet (BACKEND.md item 8).
- No `recurring_transactions` yet (item 9).
- No retry-failed UI yet.
- Password-reset deep link not wired yet.
- `sync_metadata`, `sync_status`, `local_path`, and `deleted_at` are internal
storage details; use domain models and repository methods.