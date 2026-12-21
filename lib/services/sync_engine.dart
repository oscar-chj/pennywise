import 'dart:async';

import 'package:drift/drift.dart';

import '../core/codecs.dart';
import '../core/failures.dart';
import '../data/local/app_database.dart';
import '../data/remote/remotes.dart';
import '../data/repositories/auth_repository.dart';
import '../data/repositories/receipt_repository.dart';
import 'sync_tables.dart';

enum SyncOutcome { ok, skipped, busy, retryLater, authLost }

class SyncEngine {
  SyncEngine({
    required this.db,
    required this.remote,
    required AuthRepository auth,
    required this.receipts,
  }) : authRepository = auth;

  final AppDatabase db;
  final SyncRemote remote;
  final AuthRepository authRepository;
  final ReceiptRepository receipts;

  static const _batchSize = 500;
  static const _pageSize = 1000;
  static const _overlap = Duration(seconds: 5);

  bool _running = false;

  Future<SyncOutcome> runCycle() async {
    if (_running) return SyncOutcome.busy;
    if (authRepository.currentUserId == null) return SyncOutcome.skipped;
    _running = true;
    try {
      final pushed = await _push();
      if (pushed != SyncOutcome.ok) return pushed;
      final images = await _uploadPendingImages();
      if (images != SyncOutcome.ok) return images;
      return await _pull();
    } finally {
      _running = false;
    }
  }

  Future<SyncOutcome> _push() async {
    for (final table in syncTables) {
      while (true) {
        if (authRepository.currentUserId == null) return SyncOutcome.authLost;
        final pending = await table.pendingRows(db);
        if (pending.isEmpty) break;
        final rows = pending.take(_batchSize).toList();
        final sentTs = {
          for (final row in rows)
            row['id'] as String: row['updated_at'] as String,
        };

        final List<Map<String, dynamic>> stored;
        try {
          stored = await remote.upsert(table.name, rows);
        } on RepositoryFailure catch (e) {
          if (e is AuthFailure) return SyncOutcome.authLost;
          if (e is OfflineFailure ||
              e is ServerFailure ||
              e is UnexpectedFailure) {
            return SyncOutcome.retryLater;
          }
          await db.transaction(
            () => table.markFailed(db, sentTs.keys.toList()),
          );
          continue;
        }

        await db.transaction(() async {
          for (final row in stored) {
            final id = row['id'] as String?;
            if (id == null) continue;
            final state = await table.stateOf(db, id);
            if (state == null ||
                state.syncStatus != 'pending' ||
                state.updatedAt != sentTs[id]) {
              continue;
            }
            await table.applyRow(db, row);
          }
        });
        if (stored.isEmpty) break;
      }
    }
    return SyncOutcome.ok;
  }

  Future<SyncOutcome> _pull() async {
    for (final table in syncTables) {
      var cursor = await _readCursor(table.name);
      String? afterTs;
      String? afterId;

      while (true) {
        if (authRepository.currentUserId == null) return SyncOutcome.authLost;

        final List<Map<String, dynamic>> page;
        try {
          page = await remote.pull(
            table.name,
            updatedAtGte: afterTs == null && cursor != null
                ? _cursorOverlap(cursor!)
                : null,
            afterTs: afterTs,
            afterId: afterId,
            limit: _pageSize,
          );
        } on RepositoryFailure catch (e) {
          if (e is AuthFailure) return SyncOutcome.authLost;
          return SyncOutcome.retryLater;
        }

        await db.transaction(() async {
          for (final row in page) {
            final id = row['id'] as String?;
            if (id == null) continue;
            final state = await table.stateOf(db, id);
            if (state != null && state.syncStatus == 'pending') continue;
            await table.applyRow(db, row);
          }

          final pageMax = _maxUpdatedAt(page);
          final existing = cursor;
          if (pageMax != null &&
              (existing == null ||
                  parseTimestamp(pageMax).isAfter(parseTimestamp(existing)))) {
            cursor = pageMax;
            await _writeCursor(table.name, pageMax);
          }
        });

        if (page.length < _pageSize) break;
        final last = page.last;
        final lastId = last['id'] as String?;
        final lastTs = _normalize(last['updated_at']);
        if (lastId == null || (lastTs == afterTs && lastId == afterId)) break;
        afterTs = lastTs;
        afterId = lastId;
      }
    }
    return SyncOutcome.ok;
  }

  Future<SyncOutcome> _uploadPendingImages() async {
    final rows =
        await (db.select(db.receipts)..where(
              (t) =>
                  t.storagePath.isNull() &
                  t.localPath.isNotNull() &
                  t.deletedAt.isNull(),
            ))
            .get();
    for (final row in rows) {
      if (authRepository.currentUserId == null) return SyncOutcome.authLost;
      try {
        await receipts.uploadReceiptImage(
          id: row.id,
          localPath: row.localPath!,
        );
      } on RepositoryFailure catch (e) {
        if (e is AuthFailure) return SyncOutcome.authLost;
        if (e is OfflineFailure || e is ServerFailure) {
          return SyncOutcome.retryLater;
        }
        // Validation/not-found for one image must not block the queue.
      }
    }
    return SyncOutcome.ok;
  }

  Future<String?> _readCursor(String table) async {
    final row = await (db.select(
      db.syncMetadata,
    )..where((t) => t.sourceTable.equals(table))).getSingleOrNull();
    return row?.lastPulledAt;
  }

  Future<void> _writeCursor(String table, String at) async {
    await db
        .into(db.syncMetadata)
        .insertOnConflictUpdate(
          SyncMetadataCompanion.insert(
            sourceTable: table,
            lastPulledAt: Value(at),
          ),
        );
  }
}

String _normalize(Object? value) {
  if (value == null) throw FormatException('missing updated_at');
  return timestamp(parseTimestamp(value));
}

String _cursorOverlap(String cursor) =>
    timestamp(parseTimestamp(cursor).subtract(SyncEngine._overlap));

String? _maxUpdatedAt(List<Map<String, dynamic>> page) {
  DateTime? max;
  for (final row in page) {
    final value = row['updated_at'];
    if (value == null) continue;
    final ts = parseTimestamp(value);
    if (max == null || ts.isAfter(max)) max = ts;
  }
  return max == null ? null : timestamp(max);
}
