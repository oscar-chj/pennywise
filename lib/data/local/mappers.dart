import 'package:drift/drift.dart';

import '../../core/codecs.dart';
import '../../domain/models.dart';
import 'app_database.dart';

// Drift rows -> domain models.

extension ProfileRowX on ProfileRow {
  Profile get domain => Profile(
    id: id,
    displayName: displayName,
    currency: currency,
    hourlyWageCents: hourlyWageCents,
    createdAt: parseTimestamp(createdAt),
    updatedAt: parseTimestamp(updatedAt),
  );
}

extension CategoryRowX on CategoryRow {
  Category get domain => Category(
    id: id,
    userId: userId,
    name: name,
    type: LedgerType.parse(type),
    icon: icon,
    color: color,
    createdAt: parseTimestamp(createdAt),
    updatedAt: parseTimestamp(updatedAt),
    deletedAt: _dateTimeOrNull(deletedAt),
  );
}

extension TransactionRowX on TransactionRow {
  Transaction get domain => Transaction(
    id: id,
    userId: userId,
    type: LedgerType.parse(type),
    amountCents: amountCents,
    transactionDate: parseDate(transactionDate),
    categoryId: categoryId,
    note: note,
    createdAt: parseTimestamp(createdAt),
    updatedAt: parseTimestamp(updatedAt),
    deletedAt: _dateTimeOrNull(deletedAt),
  );
}

extension BudgetRowX on BudgetRow {
  Budget get domain => Budget(
    id: id,
    userId: userId,
    categoryId: categoryId,
    month: parseDate(month),
    limitAmountCents: limitAmountCents,
    alertThreshold: alertThreshold,
    createdAt: parseTimestamp(createdAt),
    updatedAt: parseTimestamp(updatedAt),
    deletedAt: _dateTimeOrNull(deletedAt),
  );
}

extension ReceiptRowX on ReceiptRow {
  Receipt get domain => Receipt(
    id: id,
    userId: userId,
    transactionId: transactionId,
    storagePath: storagePath,
    localPath: localPath,
    merchant: merchant,
    extractedDate: _dateTimeOrNull(extractedDate),
    extractedTotalCents: extractedTotalCents,
    ocrStatus: OcrStatus.parse(ocrStatus),
    createdAt: parseTimestamp(createdAt),
    updatedAt: parseTimestamp(updatedAt),
    deletedAt: _dateTimeOrNull(deletedAt),
  );
}

extension ReceiptItemRowX on ReceiptItemRow {
  ReceiptItem get domain => ReceiptItem(
    id: id,
    receiptId: receiptId,
    name: name,
    quantity: quantity,
    priceCents: priceCents,
    categoryId: categoryId,
    createdAt: parseTimestamp(createdAt),
    updatedAt: parseTimestamp(updatedAt),
    deletedAt: _dateTimeOrNull(deletedAt),
  );
}

extension SavingsSuggestionRowX on SavingsSuggestionRow {
  SavingsSuggestion get domain => SavingsSuggestion(
    id: id,
    userId: userId,
    title: title,
    description: description,
    type: SuggestionType.parse(suggestionType),
    categoryId: categoryId,
    estimatedSavingCents: estimatedSavingCents,
    period: SuggestionPeriod.parse(period),
    status: SuggestionStatus.parse(status),
    createdAt: parseTimestamp(createdAt),
    updatedAt: parseTimestamp(updatedAt),
    deletedAt: _dateTimeOrNull(deletedAt),
  );
}

// PostgREST rows -> Drift companions (used when writing server data locally).
// `local_path` is intentionally absent so an upsert never clears it.

ProfilesCompanion profileCompanion(Map<String, dynamic> r) =>
    ProfilesCompanion.insert(
      id: r['id'] as String,
      displayName: Value(r['display_name'] as String?),
      currency: Value(r['currency'] as String? ?? 'MYR'),
      hourlyWageCents: Value(_centsOrNull(r['hourly_wage'])),
      createdAt: timestamp(parseTimestamp(r['created_at'] as Object)),
      updatedAt: timestamp(parseTimestamp(r['updated_at'] as Object)),
      syncStatus: const Value('synced'),
    );

CategoriesCompanion categoryCompanion(Map<String, dynamic> r) =>
    CategoriesCompanion.insert(
      id: r['id'] as String,
      userId: Value(r['user_id'] as String?),
      name: r['name'] as String,
      type: r['type'] as String,
      icon: Value(r['icon'] as String?),
      color: Value(r['color'] as String?),
      createdAt: timestamp(parseTimestamp(r['created_at'] as Object)),
      updatedAt: timestamp(parseTimestamp(r['updated_at'] as Object)),
      deletedAt: Value(_stringOrNull(r['deleted_at'])),
      syncStatus: const Value('synced'),
    );

TransactionsCompanion transactionCompanion(Map<String, dynamic> r) =>
    TransactionsCompanion.insert(
      id: r['id'] as String,
      userId: r['user_id'] as String,
      type: r['type'] as String,
      amountCents: centsFrom(r['amount']),
      transactionDate: dateOnly(parseDate(r['transaction_date'] as Object)),
      categoryId: Value(r['category_id'] as String?),
      note: Value(r['note'] as String?),
      createdAt: timestamp(parseTimestamp(r['created_at'] as Object)),
      updatedAt: timestamp(parseTimestamp(r['updated_at'] as Object)),
      deletedAt: Value(_stringOrNull(r['deleted_at'])),
      syncStatus: const Value('synced'),
    );

BudgetsCompanion budgetCompanion(Map<String, dynamic> r) =>
    BudgetsCompanion.insert(
      id: r['id'] as String,
      userId: r['user_id'] as String,
      categoryId: Value(r['category_id'] as String?),
      month: dateOnly(parseDate(r['month'] as Object)),
      limitAmountCents: centsFrom(r['limit_amount']),
      alertThreshold: Value((r['alert_threshold'] as num).toInt()),
      createdAt: timestamp(parseTimestamp(r['created_at'] as Object)),
      updatedAt: timestamp(parseTimestamp(r['updated_at'] as Object)),
      deletedAt: Value(_stringOrNull(r['deleted_at'])),
      syncStatus: const Value('synced'),
    );

ReceiptsCompanion receiptCompanion(Map<String, dynamic> r) =>
    ReceiptsCompanion.insert(
      id: r['id'] as String,
      userId: r['user_id'] as String,
      transactionId: Value(r['transaction_id'] as String?),
      storagePath: Value(r['storage_path'] as String?),
      merchant: Value(r['merchant'] as String?),
      extractedDate: Value(_stringOrNull(r['extracted_date'])),
      extractedTotalCents: Value(_centsOrNull(r['extracted_total'])),
      ocrStatus: Value(r['ocr_status'] as String? ?? 'none'),
      createdAt: timestamp(parseTimestamp(r['created_at'] as Object)),
      updatedAt: timestamp(parseTimestamp(r['updated_at'] as Object)),
      deletedAt: Value(_stringOrNull(r['deleted_at'])),
      syncStatus: const Value('synced'),
    );

ReceiptItemsCompanion receiptItemCompanion(Map<String, dynamic> r) =>
    ReceiptItemsCompanion.insert(
      id: r['id'] as String,
      receiptId: r['receipt_id'] as String,
      name: r['name'] as String,
      quantity: Value((r['quantity'] as num?)?.toDouble()),
      priceCents: centsFrom(r['price']),
      categoryId: Value(r['category_id'] as String?),
      createdAt: timestamp(parseTimestamp(r['created_at'] as Object)),
      updatedAt: timestamp(parseTimestamp(r['updated_at'] as Object)),
      deletedAt: Value(_stringOrNull(r['deleted_at'])),
      syncStatus: const Value('synced'),
    );

SavingsSuggestionsCompanion savingsSuggestionCompanion(
  Map<String, dynamic> r,
) => SavingsSuggestionsCompanion.insert(
  id: r['id'] as String,
  userId: r['user_id'] as String,
  title: r['title'] as String,
  description: r['description'] as String,
  suggestionType: r['suggestion_type'] as String,
  categoryId: Value(r['category_id'] as String?),
  estimatedSavingCents: centsFrom(r['estimated_saving']),
  period: r['period'] as String,
  status: Value(r['status'] as String? ?? 'new'),
  createdAt: timestamp(parseTimestamp(r['created_at'] as Object)),
  updatedAt: timestamp(parseTimestamp(r['updated_at'] as Object)),
  deletedAt: Value(_stringOrNull(r['deleted_at'])),
  syncStatus: const Value('synced'),
);

DateTime? _dateTimeOrNull(String? value) =>
    value == null ? null : parseTimestamp(value);

String? _stringOrNull(Object? value) => value as String?;

int? _centsOrNull(Object? value) => value == null ? null : centsFrom(value);
