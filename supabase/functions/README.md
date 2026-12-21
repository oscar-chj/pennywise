# Edge Functions

Three functions the Flutter client already invokes:

| Function | Caller | What it does |
| :-- | :-- | :-- |
| `process-receipt` | user JWT | Downloads the receipt image, extracts it with the AI provider, replaces the receipt's items via `apply_receipt_extraction`. |
| `generate-savings` | user JWT | Sends spending aggregates to the AI provider and replaces the `new` suggestions via `replace_savings_suggestions`. |
| `delete-account` | user JWT | Deletes the caller's Storage objects, then the auth user (service role). DB rows cascade. |

Shared code lives in `_shared/`; tests in `_tests/`.

## Secrets

The platform injects `SUPABASE_URL`, `SUPABASE_ANON_KEY` and
`SUPABASE_SERVICE_ROLE_KEY`. These five are ours:

```
AI_PROVIDER=gemini          # or openai
GEMINI_API_KEY=...
GEMINI_MODEL=...
OPENAI_API_KEY=...
OPENAI_MODEL=...
```

Provider and model names are required; nothing is hard-coded. Missing config
returns `500 ai_not_configured` before any row is touched.

Local secrets go in `supabase/functions/.env.local` (gitignored).

## Local run

```sh
npx supabase start
npx supabase db reset
npx supabase functions serve --env-file supabase/functions/.env.local
```

Tests (no host Deno needed):

```sh
docker run --rm -v "C:/path/to/pennywise/supabase/functions:/app" -w /app \
  denoland/deno:2.9.9 deno test --allow-env
# alternative, if a Deno binary is on PATH:
deno test --allow-env supabase/functions/_tests
```

## Deploy

```sh
npx supabase db push
npx supabase secrets set --env-file supabase/functions/.env.local
npx supabase functions deploy process-receipt generate-savings delete-account
```

## Smoke runbook

Drop a real receipt photo at `supabase/functions/_tests/fixtures/receipt.jpg`
(gitignored — never commit personal receipts). Then, with `API_URL`,
`ANON_KEY`, `SERVICE_KEY` from `npx supabase status`, and `SERVICE_KEY` used only
for setup:

```sh
# 1. throwaway user; keep the access_token from the response
curl -s -X POST "$API_URL/auth/v1/signup" \
  -H "apikey: $ANON_KEY" -H "Content-Type: application/json" \
  -d '{"email":"smoke@example.com","password":"password123"}'

# 2. receipt row (service role bypasses RLS, so user_id is explicit)
curl -s -X POST "$API_URL/rest/v1/receipts" \
  -H "apikey: $SERVICE_KEY" -H "Authorization: Bearer $SERVICE_KEY" \
  -H "Content-Type: application/json" \
  -d "{\"id\":\"$RECEIPT_ID\",\"user_id\":\"$USER_ID\",\"storage_path\":\"$USER_ID/$RECEIPT_ID.jpg\"}"

# 3. image
curl -s -X POST "$API_URL/storage/v1/object/receipts/$USER_ID/$RECEIPT_ID.jpg" \
  -H "Authorization: Bearer $SERVICE_KEY" -H "Content-Type: image/jpeg" \
  -H "x-upsert: true" --data-binary @supabase/functions/_tests/fixtures/receipt.jpg

# 4. extract (repeat to check re-runs do not duplicate items)
curl -s -X POST "$API_URL/functions/v1/process-receipt" \
  -H "apikey: $ANON_KEY" -H "Authorization: Bearer $TOKEN" \
  -H "Content-Type: application/json" -d "{\"receipt_id\":\"$RECEIPT_ID\"}"

# 5. savings
curl -s -X POST "$API_URL/functions/v1/generate-savings" \
  -H "apikey: $ANON_KEY" -H "Authorization: Bearer $TOKEN" \
  -H "Content-Type: application/json" -d '{"months_back":3}'

# 6. delete the account last
curl -s -o /dev/null -w "%{http_code}\n" -X POST "$API_URL/functions/v1/delete-account" \
  -H "apikey: $ANON_KEY" -H "Authorization: Bearer $TOKEN"
```

Expected: `process-receipt` returns `ocr_status: "done"` with items and warnings;
the second run soft-deletes the first batch; `generate-savings` replaces `new`
rows and leaves `dismissed`; `delete-account` returns 204 and
`storage/v1/object/list/receipts` with `{"prefix":"<uid>"}` is empty.

## Error codes

`invalid_request`, `not_found`, `receipt_busy`, `generation_busy`,
`unsupported_media_type`, `ai_not_configured`, `ai_failed`, `storage_failed`,
`internal`. Every body is `{ "error": { "code", "message" } }`.
Extraction failures are not errors: the function returns 200 with
`ocr_status: "failed"` and keeps the previous extraction.
