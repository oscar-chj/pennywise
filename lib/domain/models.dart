// Domain models. The UI never sees sync metadata or local paths.

enum LedgerType {
  income,
  expense;

  String get wire => name;

  static LedgerType parse(Object value) => value == 'income' ? income : expense;
}

enum OcrStatus {
  none,
  pending,
  done,
  failed;

  String get wire => name;

  static OcrStatus parse(Object value) =>
      values.firstWhere((e) => e.name == value, orElse: () => none);
}

enum SuggestionType {
  alternative,
  other;

  String get wire => name;

  static SuggestionType parse(Object value) =>
      value == 'alternative' ? alternative : other;
}

enum SuggestionPeriod {
  monthly,
  yearly;

  String get wire => name;

  static SuggestionPeriod parse(Object value) =>
      value == 'yearly' ? yearly : monthly;
}

enum SuggestionStatus {
  fresh,
  dismissed,
  applied;

  /// 'new' is a Dart keyword, so the wire value is mapped explicitly.
  String get wire => this == fresh ? 'new' : name;

  static SuggestionStatus parse(Object value) => switch (value) {
    'dismissed' => dismissed,
    'applied' => applied,
    _ => fresh,
  };
}

enum TransactionSort { dateDesc, dateAsc, amountDesc, amountAsc }

enum SyncStatus { pending, synced, failed }

/// What the UI is allowed to know about the Supabase user.
class AuthAccount {
  const AuthAccount({required this.id, this.email});

  final String id;
  final String? email;
}

class Profile {
  const Profile({
    required this.id,
    required this.currency,
    required this.createdAt,
    required this.updatedAt,
    this.displayName,
    this.hourlyWageCents,
  });

  final String id;
  final String? displayName;
  final String currency;
  final int? hourlyWageCents;
  final DateTime createdAt;
  final DateTime updatedAt;
}

class Category {
  const Category({
    required this.id,
    required this.name,
    required this.type,
    required this.createdAt,
    required this.updatedAt,
    this.userId,
    this.icon,
    this.color,
    this.deletedAt,
  });

  final String id;
  final String? userId;
  final String name;
  final LedgerType type;
  final String? icon;
  final String? color;
  final DateTime createdAt;
  final DateTime updatedAt;
  final DateTime? deletedAt;

  bool get isPredefined => userId == null;
}

class Transaction {
  const Transaction({
    required this.id,
    required this.userId,
    required this.type,
    required this.amountCents,
    required this.transactionDate,
    required this.createdAt,
    required this.updatedAt,
    this.categoryId,
    this.note,
    this.deletedAt,
  });

  final String id;
  final String userId;
  final LedgerType type;
  final int amountCents;
  final DateTime transactionDate;
  final String? categoryId;
  final String? note;
  final DateTime createdAt;
  final DateTime updatedAt;
  final DateTime? deletedAt;
}

class Budget {
  const Budget({
    required this.id,
    required this.userId,
    required this.month,
    required this.limitAmountCents,
    required this.alertThreshold,
    required this.createdAt,
    required this.updatedAt,
    this.categoryId,
    this.deletedAt,
  });

  final String id;
  final String userId;
  final String? categoryId;
  final DateTime month;
  final int limitAmountCents;
  final int alertThreshold;
  final DateTime createdAt;
  final DateTime updatedAt;
  final DateTime? deletedAt;
}

class Receipt {
  const Receipt({
    required this.id,
    required this.userId,
    required this.ocrStatus,
    required this.createdAt,
    required this.updatedAt,
    this.transactionId,
    this.storagePath,
    this.localPath,
    this.merchant,
    this.extractedDate,
    this.extractedTotalCents,
    this.deletedAt,
  });

  final String id;
  final String userId;
  final String? transactionId;
  final String? storagePath;
  final String? localPath;
  final String? merchant;
  final DateTime? extractedDate;
  final int? extractedTotalCents;
  final OcrStatus ocrStatus;
  final DateTime createdAt;
  final DateTime updatedAt;
  final DateTime? deletedAt;
}

class ReceiptItem {
  const ReceiptItem({
    required this.id,
    required this.receiptId,
    required this.name,
    required this.priceCents,
    required this.createdAt,
    required this.updatedAt,
    this.quantity,
    this.categoryId,
    this.deletedAt,
  });

  final String id;
  final String receiptId;
  final String name;
  final double? quantity;
  final int priceCents;
  final String? categoryId;
  final DateTime createdAt;
  final DateTime updatedAt;
  final DateTime? deletedAt;
}

class SavingsSuggestion {
  const SavingsSuggestion({
    required this.id,
    required this.userId,
    required this.title,
    required this.description,
    required this.type,
    required this.estimatedSavingCents,
    required this.period,
    required this.status,
    required this.createdAt,
    required this.updatedAt,
    this.categoryId,
    this.deletedAt,
  });

  final String id;
  final String userId;
  final String title;
  final String description;
  final SuggestionType type;
  final String? categoryId;
  final int estimatedSavingCents;
  final SuggestionPeriod period;
  final SuggestionStatus status;
  final DateTime createdAt;
  final DateTime updatedAt;
  final DateTime? deletedAt;
}

class Summary {
  const Summary({
    required this.totalIncomeCents,
    required this.totalExpenseCents,
  });

  final int totalIncomeCents;
  final int totalExpenseCents;

  int get balanceCents => totalIncomeCents - totalExpenseCents;
}

class CategorySpending {
  const CategorySpending({required this.totalCents, this.categoryId});

  final String? categoryId;
  final int totalCents;
}

class MonthlyTotal {
  const MonthlyTotal({
    required this.month,
    required this.incomeCents,
    required this.expenseCents,
  });

  final DateTime month;
  final int incomeCents;
  final int expenseCents;
}

class BudgetProgress {
  const BudgetProgress({required this.budget, required this.spentCents});

  final Budget budget;
  final int spentCents;

  int get remainingCents => budget.limitAmountCents - spentCents;

  /// Matches `get_budget_progress`: never divides by zero, rounds to 2 dp.
  double get percentUsed => budget.limitAmountCents <= 0
      ? 0
      : (spentCents / budget.limitAmountCents * 100 * 100).round() / 100;
}

class ReceiptItemDraft {
  const ReceiptItemDraft({
    required this.id,
    required this.name,
    required this.priceCents,
    this.quantity,
    this.categoryId,
  });

  final String id;
  final String name;
  final double? quantity;
  final int priceCents;
  final String? categoryId;
}

class SavingsSuggestionDraft {
  const SavingsSuggestionDraft({
    required this.id,
    required this.title,
    required this.description,
    required this.type,
    required this.estimatedSavingCents,
    required this.period,
    this.categoryId,
  });

  final String id;
  final String title;
  final String description;
  final SuggestionType type;
  final String? categoryId;
  final int estimatedSavingCents;
  final SuggestionPeriod period;
}
