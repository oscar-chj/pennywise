import 'dart:async';

import 'package:flutter/widgets.dart';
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
import 'sync_engine.dart';
import 'sync_gate.dart';
import 'sync_scheduler.dart';

/// Builds the repositories once and keeps the shared pieces (database, auth)
/// in sync with the session. No service locator; pass this down the widget
/// tree.
class AppServices with WidgetsBindingObserver {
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

    // §8: sign-in starts the sync loop; sign-out stops it and wipes local data.
    final engine = SyncEngine(
      db: db,
      remote: SupabaseSyncRemote(client),
      auth: auth,
      receipts: receipts,
    );
    scheduler = SyncScheduler(engine);
    gate.onWrite = scheduler.notifyWrite;
    WidgetsBinding.instance.addObserver(this);

    _authSubscription = auth.authStateChanges.listen((AuthAccount? user) {
      if (user == null) {
        scheduler.stop();
        db.wipe();
      } else {
        scheduler.start();
      }
    });
    if (authRemote.currentUserId != null) scheduler.start();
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

  late final SyncScheduler scheduler;
  late final StreamSubscription<AuthAccount?> _authSubscription;

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed && auth.currentUserId != null) {
      scheduler.notifyResumed();
    }
  }

  Future<void> dispose() async {
    WidgetsBinding.instance.removeObserver(this);
    scheduler.stop();
    await _authSubscription.cancel();
    await db.close();
  }
}
