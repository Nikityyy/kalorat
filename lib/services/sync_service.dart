import 'dart:math' as math;

import 'package:supabase_flutter/supabase_flutter.dart';

import '../models/models.dart';
import '../utils/app_logger.dart';
import 'database_service.dart';

bool shouldReplaceVersion(DateTime candidate, DateTime current) =>
    candidate.toUtc().isAfter(current.toUtc());

/// A clock time as it was written: a meal's time or a weight's day. They go
/// up without a zone; a column that keeps zones takes that for UTC and
/// answers with "+00:00", which made it a UTC time that showed shifted by
/// the zone's offset after the next start. Either way the written clock
/// time comes back.
DateTime wallClock(DateTime t) {
  if (!t.isUtc) return t;
  return DateTime(
    t.year,
    t.month,
    t.day,
    t.hour,
    t.minute,
    t.second,
    t.millisecond,
    t.microsecond,
  );
}

DateTime? _tryWallClock(String value) {
  final t = DateTime.tryParse(value);
  return t == null ? null : wallClock(t);
}

/// A moment (updated_at, deleted_at), sent in UTC. Read without a zone, it
/// is still UTC, so versions compare the same whatever the column keeps.
DateTime? tryParseInstant(Object? value) {
  if (value is! String) return null;
  final t = DateTime.tryParse(value);
  if (t == null || t.isUtc) return t;
  return DateTime.utc(
    t.year,
    t.month,
    t.day,
    t.hour,
    t.minute,
    t.second,
    t.millisecond,
    t.microsecond,
  );
}

/// Picks the cloud rows worth downloading in full: those missing locally or
/// newer than the local copy. [cloudIndex] holds only `id` and `updated_at`
/// (plus whatever [localUpdatedAt] needs to find the local copy), so unchanged
/// rows never cross the network.
List<String> idsNeedingDownload(
  Iterable<Map<String, dynamic>> cloudIndex,
  DateTime? Function(Map<String, dynamic> row) localUpdatedAt,
) {
  final ids = <String>[];
  for (final row in cloudIndex) {
    final local = localUpdatedAt(row);
    final cloud = tryParseInstant(row['updated_at']);
    if (local == null || cloud == null || shouldReplaceVersion(cloud, local)) {
      ids.add(row['id'] as String);
    }
  }
  return ids;
}

/// Tombstones are re-read from this long before the last completed sync, so a
/// device with a slightly wrong clock cannot make a deletion slip through.
const tombstoneOverlap = Duration(days: 1);

/// A cloud profile only supersedes a locally saved activity level when the
/// cloud profile changed after this device last synced. Older profiles can
/// contain the default "sedentary" value even when the local choice is newer.
bool shouldUseCloudActivityLevel({
  required bool localUserIsGuest,
  required DateTime? localLastSyncTimestamp,
  required DateTime? cloudProfileUpdatedAt,
}) {
  if (localUserIsGuest) return false;
  if (localLastSyncTimestamp == null) return true;
  if (cloudProfileUpdatedAt == null) return false;
  return cloudProfileUpdatedAt.toUtc().isAfter(localLastSyncTimestamp.toUtc());
}

/// Columns the meals table got later (supabase/schema.sql). A project
/// without them keeps syncing the rest.
const mealDetailColumns = [
  'components',
  'analysis_confidence',
  'analysis_note',
  'calories_min',
  'calories_max',
];

/// A meal as a row of the meals table. Photos stay on the device.
Map<String, dynamic> mealToRow(String userId, MealModel meal) => {
  'id': meal.id,
  'user_id': userId,
  'timestamp': meal.timestamp.toIso8601String(),
  'meal_name': meal.mealName,
  'calories': meal.calories,
  'protein': meal.protein,
  'carbs': meal.carbs,
  'fats': meal.fats,
  'vitamins': meal.vitamins,
  'minerals': meal.minerals,
  'is_pending': meal.isPending,
  'is_manual_entry': meal.isManualEntry,
  'is_calorie_override': meal.isCalorieOverride,
  'portion_multiplier': meal.portionMultiplier,
  'portion_unit': meal.portionUnit,
  'quantity_per_unit': meal.quantityPerUnit,
  'calories_per_100g': meal.caloriesPer100g,
  'protein_per_100g': meal.proteinPer100g,
  'carbs_per_100g': meal.carbsPer100g,
  'fats_per_100g': meal.fatsPer100g,
  'meal_context': meal.mealContext,
  'components': meal.components?.map((c) => c.toMap()).toList(),
  'analysis_confidence': meal.analysisConfidence,
  'analysis_note': meal.analysisNote,
  'calories_min': meal.caloriesMin,
  'calories_max': meal.caloriesMax,
  'updated_at': meal.updatedAt.toUtc().toIso8601String(),
};

/// The meal in a row of the meals table. What the cloud does not keep (the
/// photos, and the details where the columns are missing) comes from [local].
MealModel mealFromRow(Map<String, dynamic> row, {MealModel? local}) {
  double? number(String key) => (row[key] as num?)?.toDouble();
  Map<String, double>? amounts(String key) => (row[key] as Map?)?.map(
    (name, amount) => MapEntry('$name', (amount as num).toDouble()),
  );
  final hasDetails = row.containsKey('components');
  return MealModel(
    id: row['id'],
    timestamp: wallClock(DateTime.parse(row['timestamp'])),
    photoPaths: local?.photoPaths ?? [],
    mealName: row['meal_name'] ?? '',
    calories: number('calories') ?? 0,
    protein: number('protein') ?? 0,
    carbs: number('carbs') ?? 0,
    fats: number('fats') ?? 0,
    vitamins: amounts('vitamins'),
    minerals: amounts('minerals'),
    isPending: row['is_pending'] ?? false,
    isManualEntry: row['is_manual_entry'] ?? false,
    isCalorieOverride: row['is_calorie_override'] ?? false,
    portionMultiplier: number('portion_multiplier') ?? 1.0,
    portionUnit: row['portion_unit'] ?? 'serving',
    quantityPerUnit: number('quantity_per_unit') ?? 1.0,
    caloriesPer100g: number('calories_per_100g'),
    proteinPer100g: number('protein_per_100g'),
    carbsPer100g: number('carbs_per_100g'),
    fatsPer100g: number('fats_per_100g'),
    mealContext: row['meal_context'] as String?,
    components: hasDetails
        ? MealComponent.listFromMaps(row['components'])
        : local?.components,
    analysisConfidence: hasDetails
        ? number('analysis_confidence')
        : local?.analysisConfidence,
    analysisNote: hasDetails
        ? row['analysis_note'] as String?
        : local?.analysisNote,
    caloriesMin: hasDetails ? number('calories_min') : local?.caloriesMin,
    caloriesMax: hasDetails ? number('calories_max') : local?.caloriesMax,
    updatedAt: tryParseInstant(row['updated_at']),
  );
}

Map<String, dynamic> weightToRow(String userId, WeightModel weight) => {
  'id': '${userId}_${_dateKey(weight.date)}',
  'user_id': userId,
  'date': weight.date.toIso8601String(),
  'weight': weight.weight,
  'note': weight.note,
  'updated_at': weight.updatedAt.toUtc().toIso8601String(),
};

String _dateKey(DateTime date) => date.toIso8601String().split('T').first;

/// Cloud sync service using Supabase PostgreSQL.
/// Handles bidirectional sync between local Hive storage and Supabase.
class SyncService {
  final DatabaseService _db;
  SupabaseClient get _client => Supabase.instance.client;

  SyncService(this._db);

  /// Get the current user ID or null if guest.
  String? get _userId => _client.auth.currentUser?.id;

  /// Sync local data to Supabase cloud using bulk operations.
  Future<void> syncToCloud() async {
    final userId = _userId;
    if (userId == null) return;
    await _processSyncQueue();

    // Sync user profile
    final user = _db.getUser();
    if (user != null) {
      await _upsertProfile(userId, user);
    }

    // 1. Bulk Sync Meals to Supabase
    await _upsertMeals(userId, _db.getAllMeals());

    // 2. Bulk Sync Weights (Delta sync) to Supabase
    final weights = _db.getAllWeights();
    final pendingWeights = weights.where((w) => w.isPending).toList();
    if (pendingWeights.isNotEmpty) {
      await _client.from('weights').upsert([
        for (final weight in pendingWeights) weightToRow(userId, weight),
      ]);
      final updatedWeights = pendingWeights
          .map((w) => w.copyWith(isPending: false))
          .toList();
      await _db.saveWeightsBatch(updatedWeights);
    }

    // Update last sync timestamp
    if (user != null) {
      final updated = user.copyWith(lastSyncTimestamp: DateTime.now());
      await _db.saveUser(updated);
    }
  }

  Future<void>? _pull;

  /// Sync data from Supabase cloud to local Hive using batch database writes.
  /// Callers that arrive while a pull is running share it instead of starting
  /// a second one (app start and pull-to-refresh can overlap).
  Future<void> syncFromCloud() =>
      _pull ??= _syncFromCloud().whenComplete(() => _pull = null);

  Future<void> _syncFromCloud() async {
    final userId = _userId;
    if (userId == null) return;
    await _processSyncQueue();
    await _applyTombstones(userId);

    // Fetch profile
    final profileData = await _client
        .from('profiles')
        .select()
        .eq('id', userId)
        .maybeSingle();

    if (profileData != null) {
      var currentUser = _db.getUser();

      if (currentUser == null) {
        // Create new local user from cloud profile
        currentUser = UserModel(
          name: profileData['name'] ?? '',
          birthdate: profileData['birthdate'] != null
              ? (_tryWallClock(profileData['birthdate']) ??
                    DateTime(2000, 1, 1))
              : DateTime(2000, 1, 1),
          height: (profileData['height'] as num?)?.toDouble() ?? 170.0,
          weight: (profileData['weight'] as num?)?.toDouble() ?? 70.0,
          language: profileData['language'] ?? 'en',
          geminiApiKey: '', // API Key not synced for security
          onboardingCompleted:
              true, // If they have a profile, they are onboarded
          goal: profileData['goal'] ?? 0,
          gender: profileData['gender'] ?? 0,
          isGuest: false,
          supabaseUserId: userId,
          photoUrl: profileData['photo_url'],
          activityLevel: (profileData['activity_level'] as num?)?.toInt() ?? 0,
          dayStartHour: profileData['day_start_hour'] ?? 0,
          useAccurateMode: profileData['use_accurate_mode'] ?? true,
        );
      } else {
        // Merge cloud profile into local (cloud is source of truth for profile fields).
        // Always prefer cloud values when they exist; only keep local value as fallback.
        final cloudName = profileData['name'] as String?;
        final cloudHeight = (profileData['height'] as num?)?.toDouble();
        final cloudWeight = (profileData['weight'] as num?)?.toDouble();
        final cloudGoal = profileData['goal'] as int?;
        final cloudGender = profileData['gender'] as int?;
        final cloudBirthdate = profileData['birthdate'] != null
            ? _tryWallClock(profileData['birthdate'])
            : null;
        final cloudPhoto = profileData['photo_url'] as String?;
        final cloudActivityLevel = (profileData['activity_level'] as num?)
            ?.toInt();
        final cloudProfileUpdatedAt = tryParseInstant(
          profileData['updated_at'],
        );
        final useCloudActivityLevel = shouldUseCloudActivityLevel(
          localUserIsGuest: currentUser.isGuest,
          localLastSyncTimestamp: currentUser.lastSyncTimestamp,
          cloudProfileUpdatedAt: cloudProfileUpdatedAt,
        );
        final cloudDayStart = profileData['day_start_hour'] as int?;
        final cloudAccurateMode = profileData['use_accurate_mode'] as bool?;

        currentUser = currentUser.copyWith(
          name: (cloudName != null && cloudName.isNotEmpty)
              ? cloudName
              : currentUser.name,
          birthdate: cloudBirthdate ?? currentUser.birthdate,
          height: cloudHeight ?? currentUser.height,
          weight: cloudWeight ?? currentUser.weight,
          goal: cloudGoal ?? currentUser.goalIndex,
          gender: cloudGender ?? currentUser.genderIndex,
          photoUrl: cloudPhoto ?? currentUser.photoUrl,
          activityLevel: useCloudActivityLevel && cloudActivityLevel != null
              ? cloudActivityLevel
              : currentUser.activityLevelIndex,
          dayStartHour: cloudDayStart ?? currentUser.dayStartHour,
          useAccurateMode: cloudAccurateMode ?? currentUser.useAccurateMode,
        );
      }
      await _db.saveUser(currentUser);
    }

    // 1. Fetch and batch merge meals. A light index first, then full rows for
    // the ones that changed.
    final mealIndex = await _allRows('meals', 'id, updated_at', userId);
    final mealIds = idsNeedingDownload(
      mealIndex,
      (row) => _db.getMealById(row['id'] as String)?.updatedAt,
    );
    final mealsData = await _fetchRows('meals', userId, mealIds);

    final List<MealModel> mealsToSave = [];
    for (final mealData in mealsData) {
      final localMeal = _db.getMealById(mealData['id'] as String);
      final cloudMeal = mealFromRow(mealData, local: localMeal);
      if (localMeal != null &&
          !shouldReplaceVersion(cloudMeal.updatedAt, localMeal.updatedAt)) {
        continue;
      }
      mealsToSave.add(cloudMeal);
    }

    if (mealsToSave.isNotEmpty) {
      await _db.saveMealsBatch(mealsToSave);
    }

    // 2. Fetch and batch merge weights the same way
    final weightIndex = await _allRows(
      'weights',
      'id, date, updated_at',
      userId,
    );
    final weightIds = idsNeedingDownload(weightIndex, (row) {
      final date = DateTime.tryParse(row['date'] as String? ?? '');
      return date == null ? null : _db.getWeightByDate(date)?.updatedAt;
    });
    final weightsData = await _fetchRows('weights', userId, weightIds);

    final List<WeightModel> weightsToSave = [];
    for (final weightData in weightsData) {
      final weight = _weightFromSupabase(weightData);
      final local = _db.getWeightByDate(weight.date);
      if (local != null &&
          !shouldReplaceVersion(weight.updatedAt, local.updatedAt)) {
        continue;
      }
      weightsToSave.add(weight);
    }

    if (weightsToSave.isNotEmpty) {
      await _db.saveWeightsBatch(weightsToSave);
    }

    // Update last sync timestamp
    final user = _db.getUser();
    if (user != null) {
      final updated = user.copyWith(lastSyncTimestamp: DateTime.now());
      await _db.saveUser(updated);
    }
  }

  /// Smart merge: upload local data to cloud when logging into existing account.
  /// Preserves cloud data while adding any local-only entries.
  Future<void> mergeLocalToCloud() async {
    final userId = _userId;
    if (userId == null) return;

    // First pull cloud data
    await syncFromCloud();

    // Then push local data (upsert won't duplicate)
    await syncToCloud();
  }

  Future<void> syncNow() async {
    await syncFromCloud();
    await syncToCloud();
  }

  // --- Private helpers ---

  Future<void> _upsertProfile(String userId, UserModel user) async {
    final profile = <String, dynamic>{
      'id': userId,
      'name': user.name,
      'birthdate': user.birthdate.toIso8601String(),
      'height': user.height,
      'weight': user.weight,
      'language': user.language,
      'goal': user.goalIndex,
      'gender': user.genderIndex,
      'day_start_hour': user.dayStartHour,
      'updated_at': DateTime.now().toUtc().toIso8601String(),
      'photo_url': user.photoUrl,
      'activity_level': user.activityLevelIndex,
      'use_accurate_mode': user.useAccurateMode,
    };

    try {
      await _client.from('profiles').upsert(profile);
    } on PostgrestException catch (error) {
      // Older Supabase schemas may not have activity_level yet. Keep all
      // existing profile sync working while local Hive still persists it.
      final missingActivityColumn =
          error.code == 'PGRST204' && error.message.contains('activity_level');
      if (!missingActivityColumn) rethrow;

      profile.remove('activity_level');
      await _client.from('profiles').upsert(profile);
    }
  }

  WeightModel _weightFromSupabase(Map<String, dynamic> data) {
    return WeightModel(
      date: wallClock(DateTime.parse(data['date'])),
      weight: (data['weight'] as num).toDouble(),
      note: data['note'] as String?,
      isPending: false, // Content from cloud is by definition synced
      updatedAt: tryParseInstant(data['updated_at']),
    );
  }

  // --- Public individual sync methods for incremental updates ---

  /// Sync a single meal to cloud (create or update).
  /// Returns true if successful, false otherwise.
  Future<bool> syncMeal(MealModel meal) async {
    await _db.queueSync('meal_upsert', meal.id);
    final userId = _userId;
    if (userId == null) return false;

    try {
      final current = _db.getMealById(meal.id) ?? meal;
      if (await _canUpsert(userId, 'meal', meal.id, current.updatedAt)) {
        await _upsertMeals(userId, [current]);
      }
      await _db.removeFromSyncQueue('meal_upsert', meal.id);
      return true;
    } catch (e) {
      // Log error but don't throw - local operation should succeed
      AppLogger.error('SyncService', 'Failed to sync meal ${meal.id}', e);
      return false;
    }
  }

  /// Sync a single weight entry to cloud (create or update).
  Future<bool> syncWeight(WeightModel weight) async {
    final dateKey = _dateKey(weight.date);
    await _db.queueSync('weight_upsert', dateKey);
    final userId = _userId;
    if (userId == null) return false;

    try {
      final current = _db.getWeightByDate(weight.date) ?? weight;
      if (await _canUpsert(userId, 'weight', dateKey, current.updatedAt)) {
        await _client.from('weights').upsert(weightToRow(userId, current));
      }
      await _db.saveWeightsBatch([current.copyWith(isPending: false)]);
      await _db.removeFromSyncQueue('weight_upsert', dateKey);
      return true;
    } catch (e) {
      AppLogger.error('SyncService', 'Failed to sync weight', e);
      return false;
    }
  }

  /// Sync profile changes to cloud.
  Future<bool> syncProfile() async {
    final userId = _userId;
    if (userId == null) return false;

    try {
      final user = _db.getUser();
      if (user != null) {
        await _upsertProfile(userId, user);
        return true;
      }
      return false;
    } catch (e) {
      AppLogger.error('SyncService', 'Failed to sync profile', e);
      return false;
    }
  }

  /// Delete a meal from cloud storage.
  Future<bool> deleteMealFromCloud(String mealId) async {
    await _db.queueSync('meal_delete', mealId);
    final userId = _userId;
    if (userId == null) return false;

    try {
      await _deleteWithTombstone(userId, 'meal', mealId);
      await _db.removeFromSyncQueue('meal_delete', mealId);
      return true;
    } catch (e) {
      AppLogger.error(
        'SyncService',
        'Failed to delete meal $mealId from cloud',
        e,
      );
      return false;
    }
  }

  /// Delete a weight entry from cloud storage.
  Future<bool> deleteWeightFromCloud(DateTime date) async {
    final dateKey = _dateKey(date);
    await _db.queueSync('weight_delete', dateKey);
    final userId = _userId;
    if (userId == null) return false;

    try {
      await _deleteWithTombstone(userId, 'weight', dateKey);
      await _db.removeFromSyncQueue('weight_delete', dateKey);
      return true;
    } catch (e) {
      AppLogger.error('SyncService', 'Failed to delete weight from cloud', e);
      return false;
    }
  }

  Future<void> _deleteWithTombstone(
    String userId,
    String entityType,
    String entityId,
  ) async {
    await _client.from('sync_tombstones').upsert({
      'user_id': userId,
      'entity_type': entityType,
      'entity_id': entityId,
      'deleted_at': DateTime.now().toUtc().toIso8601String(),
    });
    if (entityType == 'meal') {
      await _client
          .from('meals')
          .delete()
          .eq('id', entityId)
          .eq('user_id', userId);
    } else {
      await _client.from('weights').delete().eq('id', '${userId}_$entityId');
    }
  }

  /// Uploads [meals], a few hundred at a time.
  Future<void> _upsertMeals(String userId, List<MealModel> meals) async {
    const chunkSize = 300;
    for (var i = 0; i < meals.length; i += chunkSize) {
      final rows = [
        for (final meal in meals.skip(i).take(chunkSize))
          mealToRow(userId, meal),
      ];
      try {
        if (_mealDetailsMissing) _dropMealDetails(rows);
        await _client.from('meals').upsert(rows);
      } on PostgrestException catch (error) {
        final columnMissing =
            error.code == 'PGRST204' &&
            mealDetailColumns.any(error.message.contains);
        if (!columnMissing) rethrow;
        _mealDetailsMissing = true;
        _dropMealDetails(rows);
        await _client.from('meals').upsert(rows);
      }
    }
  }

  /// The project's meals table has no [mealDetailColumns] yet.
  bool _mealDetailsMissing = false;

  void _dropMealDetails(List<Map<String, dynamic>> rows) {
    for (final row in rows) {
      mealDetailColumns.forEach(row.remove);
    }
  }

  /// Sends the changes that did not reach the cloud, for example because the
  /// phone was offline.
  Future<void> retryPending() async {
    try {
      await _processSyncQueue();
    } catch (e) {
      AppLogger.error('SyncService', 'Failed to send waiting changes', e);
    }
  }

  Future<void>? _queueRun;

  Future<void> _processSyncQueue() =>
      _queueRun ??= _sendSyncQueue().whenComplete(() => _queueRun = null);

  Future<void> _sendSyncQueue() async {
    final userId = _userId;
    if (userId == null) return;
    const parallel = 5;
    final items = _db.getSyncQueue();
    for (var i = 0; i < items.length; i += parallel) {
      await Future.wait(
        items.skip(i).take(parallel).map((item) async {
          final type = item['type'] as String;
          final id = item['id'] as String;
          await _sendChange(userId, type, id);
          await _db.removeFromSyncQueue(type, id);
        }),
      );
    }
  }

  Future<void> _sendChange(String userId, String type, String id) async {
    switch (type) {
      case 'meal_delete':
        await _deleteWithTombstone(userId, 'meal', id);
      case 'weight_delete':
        await _deleteWithTombstone(userId, 'weight', id);
      case 'meal_upsert':
        final meal = _db.getMealById(id);
        if (meal != null &&
            await _canUpsert(userId, 'meal', id, meal.updatedAt)) {
          await _upsertMeals(userId, [meal]);
        }
      case 'weight_upsert':
        final weight = _db.getWeightByDate(DateTime.parse(id));
        if (weight != null &&
            await _canUpsert(userId, 'weight', id, weight.updatedAt)) {
          await _client.from('weights').upsert(weightToRow(userId, weight));
        }
    }
  }

  /// [columns] of every row of the user. The server answers with a limited
  /// number of rows at a time (1000 by default), so it is asked again until
  /// all are here.
  Future<List<Map<String, dynamic>>> _allRows(
    String table,
    String columns,
    String userId, {
    String order = 'id',
    DateTime? deletedSince,
  }) async {
    final rows = <Map<String, dynamic>>[];
    while (true) {
      var query = _client.from(table).select(columns).eq('user_id', userId);
      if (deletedSince != null) {
        query = query.gte('deleted_at', deletedSince.toIso8601String());
      }
      final page = await query
          .order(order)
          .range(rows.length, rows.length + 999)
          .count(CountOption.exact);
      rows.addAll(page.data);
      if (page.data.isEmpty || rows.length >= page.count) return rows;
    }
  }

  /// Full rows for [ids], fetched in chunks that keep the request URL short.
  Future<List<Map<String, dynamic>>> _fetchRows(
    String table,
    String userId,
    List<String> ids,
  ) async {
    const chunkSize = 80;
    final rows = <Map<String, dynamic>>[];
    for (var i = 0; i < ids.length; i += chunkSize) {
      final chunk = ids.sublist(i, math.min(i + chunkSize, ids.length));
      rows.addAll(
        await _client
            .from(table)
            .select()
            .eq('user_id', userId)
            .inFilter('id', chunk),
      );
    }
    return rows;
  }

  Future<void> _applyTombstones(String userId) async {
    final started = DateTime.now().toUtc();
    final cursorKey = 'tombstones_$userId';
    final cursor = _db.getSyncCursor(cursorKey);
    final rows = await _allRows(
      'sync_tombstones',
      'entity_type, entity_id, deleted_at',
      userId,
      order: 'entity_id',
      deletedSince: cursor?.subtract(tombstoneOverlap),
    );
    for (final row in rows) {
      final type = row['entity_type'];
      final id = row['entity_id'] as String;
      final deletedAt = tryParseInstant(row['deleted_at']);
      if (deletedAt == null) continue;
      if (type == 'meal') {
        final local = _db.getMealById(id);
        if (local != null && shouldReplaceVersion(deletedAt, local.updatedAt)) {
          await _db.deleteMeal(id);
        }
      } else if (type == 'weight') {
        final date = DateTime.parse(id);
        final local = _db.getWeightByDate(date);
        if (local != null && shouldReplaceVersion(deletedAt, local.updatedAt)) {
          await _db.deleteWeight(date);
        }
      }
    }
    await _db.setSyncCursor(cursorKey, started);
  }

  Future<bool> _canUpsert(
    String userId,
    String entityType,
    String entityId,
    DateTime localUpdatedAt,
  ) async {
    final isMeal = entityType == 'meal';
    final (tombstone, remote) = await (
      _client
          .from('sync_tombstones')
          .select('deleted_at')
          .eq('user_id', userId)
          .eq('entity_type', entityType)
          .eq('entity_id', entityId)
          .maybeSingle(),
      _client
          .from(isMeal ? 'meals' : 'weights')
          .select('updated_at')
          .eq('id', isMeal ? entityId : '${userId}_$entityId')
          .maybeSingle(),
    ).wait;
    final versions = [tombstone?['deleted_at'], remote?['updated_at']];
    return versions
        .map(tryParseInstant)
        .nonNulls
        .every((version) => shouldReplaceVersion(localUpdatedAt, version));
  }
}
