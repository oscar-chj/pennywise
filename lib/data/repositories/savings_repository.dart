import 'package:drift/drift.dart';

import '../../core/codecs.dart';
import '../../core/failures.dart';
import '../../core/validate.dart';
import '../../domain/models.dart';
import '../../services/sync_gate.dart';
import '../local/app_database.dart';
import '../local/mappers.dart';
import '../remote/remotes.dart';

class SavingsRepository with RemotePush {
  SavingsRepository(this._db, this._remote, this._auth, this.gate);

  final AppDatabase _db;
  final SavingsRemote _remote;
  final AuthRemote _auth;
  @override
  final SyncGate gate;

  String _uid() {
    final uid = _auth.currentUserId;
    if (uid == null) throw const AuthFailure('not signed in');
    return uid;
  }

  Future<SavingsSuggestionRow?> _local(String id) =>
      (_db.select(_db.savingsSuggestions)..where(
            (t) =>
                t.id.equals(id) &
                t.userId.equals(_uid()) &
                t.deletedAt.isNull(),
          ))
          .getSingleOrNull();

  Future<void> _markSynced(List<String> ids) async {
    if (ids.isEmpty) return;
    await (_db.update(_db.savingsSuggestions)..where((t) => t.id.isIn(ids)))
        .write(const SavingsSuggestionsCompanion(syncStatus: Value('synced')));
  }

  /// Normally written by `generate-savings`, but callable directly.
  Future<List<SavingsSuggestion>> createSuggestions(
    List<SavingsSuggestionDraft> items,
  ) async {
    if (items.isEmpty) return const [];
    final uid = _uid();
    final now = timestamp(DateTime.now().toUtc());
    final companions = <SavingsSuggestionsCompanion>[];
    for (final item in items) {
      final title = requireText(item.title, field: 'title', max: 120);
      final description = requireText(
        item.description,
        field: 'description',
        max: 2000,
      );
      requireNonNegative(item.estimatedSavingCents, 'estimated_saving');
      companions.add(
        SavingsSuggestionsCompanion.insert(
          id: item.id,
          userId: uid,
          title: title,
          description: description,
          suggestionType: item.type.wire,
          categoryId: Value(item.categoryId),
          estimatedSavingCents: item.estimatedSavingCents,
          period: item.period.wire,
          createdAt: now,
          updatedAt: now,
        ),
      );
    }

    await _db.batch((b) => b.insertAll(_db.savingsSuggestions, companions));

    final ids = items.map((i) => i.id).toList();
    await push(
      () => _remote.insertAll([
        for (final item in items)
          {
            'id': item.id,
            'title': item.title.trim(),
            'description': item.description.trim(),
            'suggestion_type': item.type.wire,
            'category_id': item.categoryId,
            'estimated_saving': centsToJson(item.estimatedSavingCents),
            'period': item.period.wire,
            'created_at': now,
            'updated_at': now,
          },
      ]),
      () => _markSynced(ids),
    );

    final rows =
        await (_db.select(_db.savingsSuggestions)
              ..where((t) => t.id.isIn(ids))
              ..orderBy([(t) => OrderingTerm.desc(t.estimatedSavingCents)]))
            .get();
    return rows.map((r) => r.domain).toList();
  }

  /// `null` status means every status (§6.7 default is `new`).
  Future<List<SavingsSuggestion>> getSuggestions({
    SuggestionStatus? status = SuggestionStatus.fresh,
    int? limit,
  }) async {
    final q = _db.select(_db.savingsSuggestions)
      ..where((t) => t.userId.equals(_uid()) & t.deletedAt.isNull())
      ..orderBy([(t) => OrderingTerm.desc(t.estimatedSavingCents)]);
    if (status != null) q.where((t) => t.status.equals(status.wire));
    if (limit != null) q.limit(limit);
    return (await q.get()).map((r) => r.domain).toList();
  }

  Future<SavingsSuggestion> updateSuggestionStatus({
    required String id,
    required SuggestionStatus status,
  }) async {
    if (await _local(id) == null) {
      throw NotFoundFailure('suggestion $id not found');
    }
    final now = timestamp(DateTime.now().toUtc());

    await (_db.update(
      _db.savingsSuggestions,
    )..where((t) => t.id.equals(id))).write(
      SavingsSuggestionsCompanion(
        status: Value(status.wire),
        updatedAt: Value(now),
        syncStatus: const Value('pending'),
      ),
    );
    await push(
      () => _remote.patch(id, {'status': status.wire, 'updated_at': now}),
      () => _markSynced([id]),
    );
    return (await _local(id))!.domain;
  }

  Future<void> deleteSuggestion(String id) async {
    if (await _local(id) == null) {
      throw NotFoundFailure('suggestion $id not found');
    }
    final now = timestamp(DateTime.now().toUtc());

    await (_db.update(
      _db.savingsSuggestions,
    )..where((t) => t.id.equals(id))).write(
      SavingsSuggestionsCompanion(
        deletedAt: Value(now),
        updatedAt: Value(now),
        syncStatus: const Value('pending'),
      ),
    );
    await push(
      () => _remote.patch(id, {'deleted_at': now, 'updated_at': now}),
      () => _markSynced([id]),
    );
  }

  /// Clears one status, or all when [status] is null.
  Future<void> clearSuggestions({SuggestionStatus? status}) async {
    final uid = _uid();
    final q = _db.select(_db.savingsSuggestions)
      ..where((t) => t.userId.equals(uid) & t.deletedAt.isNull());
    if (status != null) q.where((t) => t.status.equals(status.wire));
    final ids = (await q.get()).map((r) => r.id).toList();
    if (ids.isEmpty) return;

    final now = timestamp(DateTime.now().toUtc());
    await (_db.update(
      _db.savingsSuggestions,
    )..where((t) => t.id.isIn(ids))).write(
      SavingsSuggestionsCompanion(
        deletedAt: Value(now),
        updatedAt: Value(now),
        syncStatus: const Value('pending'),
      ),
    );
    await push(
      () => _remote.patchWhereStatus(status, {
        'deleted_at': now,
        'updated_at': now,
      }),
      () => _markSynced(ids),
    );
  }

  /// Runs `generate-savings`, then pulls the batch it wrote and caches it as
  /// `synced` (§7.8).
  Future<List<SavingsSuggestion>> generateSuggestions({int? monthsBack}) async {
    await _remote.invokeGenerate(monthsBack);

    final rows = await _remote.fetchByStatus(SuggestionStatus.fresh);
    if (rows.isNotEmpty) {
      await _db.batch(
        (b) => b.insertAllOnConflictUpdate(
          _db.savingsSuggestions,
          rows.map(savingsSuggestionCompanion).toList(),
        ),
      );
    }

    return getSuggestions(status: SuggestionStatus.fresh);
  }
}
