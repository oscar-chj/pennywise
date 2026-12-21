-- 20261213091400_receipt_item_quantity_precision.sql
-- Weighed items need more than 3 decimal places: at kilogram scale
-- numeric(10,3) rounds to the nearest gram, and receipt AI emits fractional
-- weights (e.g. 0.3456 kg). numeric(12,4) keeps 0.1 g resolution.

alter table public.receipt_items
  alter column quantity type numeric(12, 4);

comment on column public.receipt_items.quantity is
  'Fractional quantity (weights included). 4 decimal places; > 0 when present.';
