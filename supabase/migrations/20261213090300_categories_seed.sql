-- 20261213090300_categories_seed.sql
-- Predefined categories (user_id = null).
--
-- IDs are fixed and stable so the Flutter/Drift seed can hard-code the same
-- values and both sides agree without a lookup by name.
-- Icons are Material icon names; colours are UI hints only.
-- Re-running this migration is safe thanks to ON CONFLICT (id) DO NOTHING.

insert into public.categories (id, user_id, name, type, icon, color)
values
  -- Expenses
  ('c0000000-0000-4000-8000-000000000001', null, 'Food & Dining',   'expense', 'restaurant',    '#EF4444'),
  ('c0000000-0000-4000-8000-000000000002', null, 'Groceries',       'expense', 'shopping_cart', '#F97316'),
  ('c0000000-0000-4000-8000-000000000003', null, 'Transport',       'expense', 'directions_car','#F59E0B'),
  ('c0000000-0000-4000-8000-000000000004', null, 'Housing',         'expense', 'home',          '#84CC16'),
  ('c0000000-0000-4000-8000-000000000005', null, 'Utilities',       'expense', 'bolt',          '#10B981'),
  ('c0000000-0000-4000-8000-000000000006', null, 'Shopping',        'expense', 'shopping_bag',  '#14B8A6'),
  ('c0000000-0000-4000-8000-000000000007', null, 'Health',          'expense', 'local_hospital','#06B6D4'),
  ('c0000000-0000-4000-8000-000000000008', null, 'Entertainment',   'expense', 'movie',         '#3B82F6'),
  ('c0000000-0000-4000-8000-000000000009', null, 'Education',       'expense', 'school',        '#6366F1'),
  ('c0000000-0000-4000-8000-000000000010', null, 'Insurance',       'expense', 'shield',        '#8B5CF6'),
  ('c0000000-0000-4000-8000-000000000011', null, 'Travel',          'expense', 'flight',        '#A855F7'),
  ('c0000000-0000-4000-8000-000000000012', null, 'Subscriptions',   'expense', 'subscriptions', '#D946EF'),
  ('c0000000-0000-4000-8000-000000000013', null, 'Personal Care',   'expense', 'spa',           '#EC4899'),
  ('c0000000-0000-4000-8000-000000000014', null, 'Gifts & Donations','expense','redeem',        '#F43F5E'),
  ('c0000000-0000-4000-8000-000000000015', null, 'Fees & Charges',  'expense', 'receipt_long',  '#64748B'),
  ('c0000000-0000-4000-8000-000000000016', null, 'Other',           'expense', 'category',      '#94A3B8'),

  -- Income
  ('c0000000-0000-4000-8000-000000000101', null, 'Salary',          'income',  'payments',      '#22C55E'),
  ('c0000000-0000-4000-8000-000000000102', null, 'Freelance',       'income',  'work',          '#4ADE80'),
  ('c0000000-0000-4000-8000-000000000103', null, 'Business',        'income',  'storefront',    '#16A34A'),
  ('c0000000-0000-4000-8000-000000000104', null, 'Investment',      'income',  'trending_up',   '#14B8A6'),
  ('c0000000-0000-4000-8000-000000000105', null, 'Gifts Received',  'income',  'redeem',        '#0EA5E9'),
  ('c0000000-0000-4000-8000-000000000106', null, 'Other Income',    'income',  'add_circle',    '#94A3B8')
on conflict (id) do nothing;
