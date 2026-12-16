import 'dart:async';

import 'package:supabase_flutter/supabase_flutter.dart';

import '../data/local/app_database.dart';
import '../data/remote/supabase_remotes.dart';
import '../data/repositories/auth_repository.dart';
import '../data/repositories/budget_repository.dart';
import '../data/repositories/category_repository.dart';
import '../data/repositories/profile_repository.dart';
import '../data/repositories/receipt_item_repository.dart';
import '../data/repositories/receipt_repository.dart';
import '../data/repositories/savings_repository.dart';
import '../data/repositories/transaction_repository.dart';
import '../domain/models.dart';
import 'sync_gate.dart';

/// Builds the repositories once and keeps the shared pieces (database, auth)
/// in sync with the session. No service locator; pass this down the widget
/// tree.
class AppServices {
  AppServices({required this.db, required SupabaseClient client}) {
    final authRemote = SupabaseAuthRemote(client);
    auth = AuthRepository(authRemote);
    gate = SyncGate(() => authRemote.currentUserId != null);
    profile = ProfileRepository(
      db,
      SupabaseProfilesRemote(client),
      authRemote,
      gate,
    );
    categories = CategoryRepository(
      db,
      SupabaseCategoriesRemote(client),
      authRemote,
      gate,
    );
    transactions = TransactionRepository(
      db,
      SupabaseTransactionsRemote(client),
      authRemote,
      gate,
    );
    budgets = BudgetRepository(
      db,
      SupabaseBudgetsRemote(client),
      authRemote,
      gate,
    );
    receipts = ReceiptRepository(
      db,
      SupabaseReceiptsRemote(client),
      SupabaseReceiptItemsRemote(client),
      authRemote,
      gate,
    );
    receiptItems = ReceiptItemRepository(
      db,
      SupabaseReceiptItemsRemote(client),
      authRemote,
      gate,
    );
    savings = SavingsRepository(
      db,
      SupabaseSavingsRemote(client),
      authRemote,
      gate,
    );

    // §8.6: a signed-out device must not keep the previous user's rows.
    _authSubscription = auth.authStateChanges.listen((AuthAccount? user) {
      if (user == null) db.wipe();
    });
  }

  final AppDatabase db;
  late final AuthRepository auth;
  late final SyncGate gate;
  late final ProfileRepository profile;
  late final CategoryRepository categories;
  late final TransactionRepository transactions;
  late final BudgetRepository budgets;
  late final ReceiptRepository receipts;
  late final ReceiptItemRepository receiptItems;
  late final SavingsRepository savings;

  late final StreamSubscription<AuthAccount?> _authSubscription;

  Future<void> dispose() async {
    await _authSubscription.cancel();
    await db.close();
  }
}
