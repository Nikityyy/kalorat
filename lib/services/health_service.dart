import 'dart:math' as math;

import 'package:health/health.dart';
import '../models/models.dart';
import '../utils/app_logger.dart';
import '../utils/platform_utils.dart';

/// Unified health service for Apple Health and Google Health Connect
class HealthService {
  static final HealthService _instance = HealthService._internal();
  factory HealthService({Health? health}) =>
      health == null ? _instance : HealthService._internal(health);
  HealthService._internal([Health? health]) : _health = health ?? Health();

  final Health _health;
  bool _isConfigured = false;

  // Health data types we need for nutrition tracking
  static const List<HealthDataType> _nutritionTypes = [
    HealthDataType.DIETARY_ENERGY_CONSUMED,
    HealthDataType.DIETARY_PROTEIN_CONSUMED,
    HealthDataType.DIETARY_CARBS_CONSUMED,
    HealthDataType.DIETARY_FATS_CONSUMED,
  ];

  static const List<HealthDataType> _weightTypes = [HealthDataType.WEIGHT];

  List<HealthDataType> get _allTypes => [..._nutritionTypes, ..._weightTypes];

  // For permissions on Android (Health Connect), we must request the grouped NUTRITION type
  // instead of individual dietary types.
  List<HealthDataType> get _permissionTypes {
    if (PlatformUtils.isAndroid) {
      // Note: DIETARY_ENERGY_CONSUMED writes to Nutrition record, so NUTRITION permission covers it.
      return [HealthDataType.NUTRITION, HealthDataType.WEIGHT];
    }
    return _allTypes;
  }

  /// Configure the health plugin. Must be called before any other method.
  Future<void> configure() async {
    if (PlatformUtils.isWeb) return; // Health not available on web
    if (_isConfigured) return;
    await _health.configure();
    _isConfigured = true;
  }

  /// Check if Health Connect is available on Android
  Future<bool> isHealthConnectAvailable() async {
    if (PlatformUtils.isWeb) return false; // Not available on web
    if (!PlatformUtils.isAndroid) return true; // iOS always has HealthKit

    try {
      final status = await _health.getHealthConnectSdkStatus();
      return status == HealthConnectSdkStatus.sdkAvailable;
    } catch (e) {
      return false;
    }
  }

  /// Check if we have the required health permissions
  Future<bool> hasPermissions() async {
    if (PlatformUtils.isWeb) return false; // Not available on web
    await configure();

    try {
      final result = await _health.hasPermissions(
        _permissionTypes,
        permissions: _permissionTypes
            .map((_) => HealthDataAccess.READ_WRITE)
            .toList(),
      );
      return result ?? false;
    } catch (e) {
      return false;
    }
  }

  /// Request health permissions from the user
  Future<bool> requestPermissions() async {
    if (PlatformUtils.isWeb) return false; // Not available on web
    await configure();

    try {
      final granted = await _health.requestAuthorization(
        _permissionTypes,
        permissions: _permissionTypes
            .map((_) => HealthDataAccess.READ_WRITE)
            .toList(),
      );
      return granted;
    } catch (e) {
      return false;
    }
  }

  /// Revoke health permissions
  Future<void> revokePermissions() async {
    if (PlatformUtils.isWeb) return; // Not available on web
    try {
      await _health.revokePermissions();
    } catch (e) {
      // Ignore errors when revoking
    }
  }

  /// Writes and deletes run one after another, so a quick edit after a save
  /// cannot overtake it.
  Future<void> _queue = Future.value();

  Future<bool> _inOrder(Future<bool> Function() work) {
    final result = _queue.then((_) async {
      if (PlatformUtils.isWeb) return false;
      try {
        await configure();
        return await work();
      } catch (e) {
        AppLogger.warning('HealthService', 'Health not updated: $e');
        return false;
      }
    });
    _queue = result;
    return result;
  }

  static String _mealRecord(String id) => 'meal-$id';
  static String _weightRecord(DateTime date) =>
      'weight-${date.year}-${date.month}-${date.day}';

  /// Writes [meal], in place of [previous] when it was written before.
  /// Health Connect finds the old record by its id; Apple Health has no such
  /// id, so there the old samples are taken out first.
  Future<bool> writeMealData(MealModel meal, {MealModel? previous}) =>
      _inOrder(() async {
        if (previous != null && !PlatformUtils.isAndroid) {
          await _deleteMealSamples(previous.timestamp);
        }
        return _health.writeMeal(
          name: meal.mealName,
          startTime: meal.timestamp,
          endTime: meal.timestamp.add(const Duration(minutes: 1)),
          clientRecordId: _mealRecord(meal.id),
          clientRecordVersion: meal.updatedAt.millisecondsSinceEpoch.toDouble(),
          caloriesConsumed: math.max(0, meal.calories),
          protein: math.max(0, meal.protein),
          carbohydrates: math.max(0, meal.carbs),
          fatTotal: math.max(0, meal.fats),
          mealType: MealType.UNKNOWN,
        );
      });

  Future<bool> deleteMeal(MealModel meal) => _inOrder(
    () => PlatformUtils.isAndroid
        ? _health.deleteByClientRecordId(
            dataTypeKey: HealthDataType.NUTRITION,
            clientRecordId: _mealRecord(meal.id),
          )
        : _deleteMealSamples(meal.timestamp),
  );

  /// Takes out what this app wrote for the meal eaten at [at]. Apple Health
  /// only lets an app delete its own samples.
  Future<bool> _deleteMealSamples(DateTime at) async {
    var deleted = true;
    for (final type in _nutritionTypes) {
      deleted &= await _health.delete(
        type: type,
        startTime: at,
        endTime: at.add(const Duration(milliseconds: 1)),
      );
    }
    return deleted;
  }

  /// Writes the weight of [date]'s day, in place of an earlier one.
  Future<bool> writeWeight(double weightKg, DateTime date) =>
      _inOrder(() async {
        if (!PlatformUtils.isAndroid) await _deleteWeightSamples(date);
        return _health.writeHealthData(
          value: weightKg,
          type: HealthDataType.WEIGHT,
          startTime: date,
          endTime: date,
          unit: HealthDataUnit.KILOGRAM,
          clientRecordId: _weightRecord(date),
          clientRecordVersion: DateTime.now().millisecondsSinceEpoch.toDouble(),
        );
      });

  Future<bool> deleteWeight(DateTime date) => _inOrder(
    () => PlatformUtils.isAndroid
        ? _health.deleteByClientRecordId(
            dataTypeKey: HealthDataType.WEIGHT,
            clientRecordId: _weightRecord(date),
          )
        : _deleteWeightSamples(date),
  );

  Future<bool> _deleteWeightSamples(DateTime date) => _health.delete(
    type: HealthDataType.WEIGHT,
    startTime: DateTime(date.year, date.month, date.day),
    endTime: DateTime(date.year, date.month, date.day + 1),
  );
}
