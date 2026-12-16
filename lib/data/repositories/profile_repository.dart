import 'package:drift/drift.dart';

import '../../core/codecs.dart';
import '../../core/failures.dart';
import '../../core/optional.dart';
import '../../core/validate.dart';
import '../../domain/models.dart';
import '../../services/sync_gate.dart';
import '../local/app_database.dart';
import '../local/mappers.dart';
import '../remote/remotes.dart';

class ProfileRepository with RemotePush {
  ProfileRepository(this._db, this._remote, this._auth, this.gate);

  final AppDatabase _db;
  final ProfilesRemote _remote;
  final AuthRemote _auth;
  @override
  final SyncGate gate;

  String _uid() {
    final uid = _auth.currentUserId;
    if (uid == null) throw const AuthFailure('not signed in');
    return uid;
  }

  Future<ProfileRow?> _local(String id) => (_db.select(
    _db.profiles,
  )..where((t) => t.id.equals(id))).getSingleOrNull();

  Future<void> _markSynced(String id) async {
    await (_db.update(_db.profiles)..where((t) => t.id.equals(id))).write(
      const ProfilesCompanion(syncStatus: Value('synced')),
    );
  }

  /// The DB trigger creates the row on sign-up; this is the §6.1 fallback and
  /// the first-login read.
  Future<Profile?> getMyProfile() async {
    final uid = _auth.currentUserId;
    if (uid == null) return null;
    final local = await _local(uid);
    if (local != null) return local.domain;
    try {
      final row = await _remote.fetch(uid);
      if (row == null) return await createProfile();
      await _db
          .into(_db.profiles)
          .insertOnConflictUpdate(profileCompanion(row));
      return (await _local(uid))?.domain;
    } on OfflineFailure {
      return null;
    }
  }

  Future<Profile> createProfile({
    String? id,
    String? displayName,
    String currency = 'MYR',
    int? hourlyWageCents,
  }) async {
    final uid = id ?? _uid();
    if (uid != _uid()) {
      throw const ValidationFailure('profile id must be the signed-in user');
    }
    final name = displayName == null
        ? null
        : requireText(displayName, field: 'display_name', max: 80);
    final code = requireCurrency(currency);
    if (hourlyWageCents != null) {
      requireNonNegative(hourlyWageCents, 'hourly_wage');
    }

    final now = DateTime.now().toUtc();
    await _db
        .into(_db.profiles)
        .insert(
          ProfilesCompanion.insert(
            id: uid,
            displayName: Value(name),
            currency: Value(code),
            hourlyWageCents: Value(hourlyWageCents),
            createdAt: timestamp(now),
            updatedAt: timestamp(now),
          ),
          mode: InsertMode.insertOrReplace,
        );

    await push(
      () => _remote.insert({
        'id': uid,
        'display_name': ?name,
        'currency': code,
        if (hourlyWageCents != null)
          'hourly_wage': centsToJson(hourlyWageCents),
        'created_at': timestamp(now),
        'updated_at': timestamp(now),
      }),
      () => _markSynced(uid),
    );

    return (await _local(uid))!.domain;
  }

  Future<Profile> updateProfile({
    Optional<String?> displayName = const Optional.absent(),
    Optional<String?> currency = const Optional.absent(),
    Optional<int?> hourlyWageCents = const Optional.absent(),
  }) async {
    final uid = _uid();
    if (await _local(uid) == null) {
      throw NotFoundFailure('profile $uid not found');
    }
    final now = DateTime.now().toUtc();
    var companion = ProfilesCompanion(
      updatedAt: Value(timestamp(now)),
      syncStatus: const Value('pending'),
    );
    final changes = <String, Object?>{'updated_at': timestamp(now)};

    if (displayName.isPresent) {
      final name = displayName.value == null
          ? null
          : requireText(displayName.value!, field: 'display_name', max: 80);
      companion = companion.copyWith(displayName: Value(name));
      changes['display_name'] = name;
    }
    if (currency.isPresent) {
      final code = currency.value == null
          ? 'MYR'
          : requireCurrency(currency.value!);
      companion = companion.copyWith(currency: Value(code));
      changes['currency'] = code;
    }
    if (hourlyWageCents.isPresent) {
      final wage = hourlyWageCents.value;
      if (wage != null) requireNonNegative(wage, 'hourly_wage');
      companion = companion.copyWith(hourlyWageCents: Value(wage));
      changes['hourly_wage'] = wage == null ? null : centsToJson(wage);
    }

    await (_db.update(
      _db.profiles,
    )..where((t) => t.id.equals(uid))).write(companion);
    await push(() => _remote.patch(uid, changes), () => _markSynced(uid));
    return (await _local(uid))!.domain;
  }

  /// Service-role Edge Function, then the local database goes away (§8.6).
  Future<void> deleteAccount() async {
    await _remote.deleteAccount();
    await _db.wipe();
    await _auth.signOut();
  }
}
