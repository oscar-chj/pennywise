-- 20261213091300_savings_type_check.sql
-- BACKEND.md 4.7 defines suggestion_type as 'alternative' / 'other'.
-- 20261213090800_savings_suggestions.sql also allowed a 'subscription' value
-- that the design doc never had; drop it so the two stay in sync.

-- The generate-savings Edge Function does not exist yet, so no row should use
-- the value. This keeps the migration safe if one was inserted by hand.
update public.savings_suggestions
   set suggestion_type = 'other'
 where suggestion_type = 'subscription';

alter table public.savings_suggestions
  drop constraint savings_suggestions_type_valid;

alter table public.savings_suggestions
  add constraint savings_suggestions_type_valid
  check (suggestion_type in ('alternative', 'other'));
