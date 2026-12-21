import 'package:drift/drift.dart';
import 'package:drift_flutter/drift_flutter.dart';

import '../../core/codecs.dart';
import 'tables.dart';

part 'app_database.g.dart';

@DriftDatabase(
  tables: [
    Profiles,
    Categories,
    Transactions,
    Budgets,
    Receipts,
    ReceiptItems,
    SavingsSuggestions,
    SyncMetadata,
  ],
)
class AppDatabase extends _$AppDatabase {
  AppDatabase() : super(driftDatabase(name: 'pennywise'));

  AppDatabase.forTesting(super.e);

  @override
  int get schemaVersion => 1;

  @override
  MigrationStrategy get migration => MigrationStrategy(
    onCreate: (m) async {
      await m.createAll();
      await _seedCategories();
    },
  );

  /// Sign-out wipes local data (§8.6).
  Future<void> wipe() async {
    await transaction(() async {
      for (final table in allTables) {
        await delete(table).go();
      }
    });
  }

  /// The 22 predefined categories from
  /// `supabase/migrations/20261213090300_categories_seed.sql`, same fixed ids
  /// so both sides agree without a name lookup.
  Future<void> _seedCategories() async {
    final now = timestamp(DateTime.now());
    const rows = <(String, String, String, String, String)>[
      (
        'c0000000-0000-4000-8000-000000000001',
        'Food & Dining',
        'expense',
        'restaurant',
        '#EF4444',
      ),
      (
        'c0000000-0000-4000-8000-000000000002',
        'Groceries',
        'expense',
        'shopping_cart',
        '#F97316',
      ),
      (
        'c0000000-0000-4000-8000-000000000003',
        'Transport',
        'expense',
        'directions_car',
        '#F59E0B',
      ),
      (
        'c0000000-0000-4000-8000-000000000004',
        'Housing',
        'expense',
        'home',
        '#84CC16',
      ),
      (
        'c0000000-0000-4000-8000-000000000005',
        'Utilities',
        'expense',
        'bolt',
        '#10B981',
      ),
      (
        'c0000000-0000-4000-8000-000000000006',
        'Shopping',
        'expense',
        'shopping_bag',
        '#14B8A6',
      ),
      (
        'c0000000-0000-4000-8000-000000000007',
        'Health',
        'expense',
        'local_hospital',
        '#06B6D4',
      ),
      (
        'c0000000-0000-4000-8000-000000000008',
        'Entertainment',
        'expense',
        'movie',
        '#3B82F6',
      ),
      (
        'c0000000-0000-4000-8000-000000000009',
        'Education',
        'expense',
        'school',
        '#6366F1',
      ),
      (
        'c0000000-0000-4000-8000-000000000010',
        'Insurance',
        'expense',
        'shield',
        '#8B5CF6',
      ),
      (
        'c0000000-0000-4000-8000-000000000011',
        'Travel',
        'expense',
        'flight',
        '#A855F7',
      ),
      (
        'c0000000-0000-4000-8000-000000000012',
        'Subscriptions',
        'expense',
        'subscriptions',
        '#D946EF',
      ),
      (
        'c0000000-0000-4000-8000-000000000013',
        'Personal Care',
        'expense',
        'spa',
        '#EC4899',
      ),
      (
        'c0000000-0000-4000-8000-000000000014',
        'Gifts & Donations',
        'expense',
        'redeem',
        '#F43F5E',
      ),
      (
        'c0000000-0000-4000-8000-000000000015',
        'Fees & Charges',
        'expense',
        'receipt_long',
        '#64748B',
      ),
      (
        'c0000000-0000-4000-8000-000000000016',
        'Other',
        'expense',
        'category',
        '#94A3B8',
      ),
      (
        'c0000000-0000-4000-8000-000000000101',
        'Salary',
        'income',
        'payments',
        '#22C55E',
      ),
      (
        'c0000000-0000-4000-8000-000000000102',
        'Freelance',
        'income',
        'work',
        '#4ADE80',
      ),
      (
        'c0000000-0000-4000-8000-000000000103',
        'Business',
        'income',
        'storefront',
        '#16A34A',
      ),
      (
        'c0000000-0000-4000-8000-000000000104',
        'Investment',
        'income',
        'trending_up',
        '#14B8A6',
      ),
      (
        'c0000000-0000-4000-8000-000000000105',
        'Gifts Received',
        'income',
        'redeem',
        '#0EA5E9',
      ),
      (
        'c0000000-0000-4000-8000-000000000106',
        'Other Income',
        'income',
        'add_circle',
        '#94A3B8',
      ),
    ];
    await batch(
      (b) => b.insertAll(categories, [
        for (final r in rows)
          CategoriesCompanion.insert(
            id: r.$1,
            name: r.$2,
            type: r.$3,
            icon: Value(r.$4),
            color: Value(r.$5),
            createdAt: now,
            updatedAt: now,
            syncStatus: const Value('synced'),
          ),
      ]),
    );
  }
}
