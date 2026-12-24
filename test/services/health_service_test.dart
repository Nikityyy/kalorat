import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:health/health.dart';
import 'package:kalorat/services/health_service.dart';
import 'package:mocktail/mocktail.dart';

import '../helpers/test_data.dart';

class _MockHealth extends Mock implements Health {}

void main() {
  late _MockHealth health;
  late List<String> calls;

  setUpAll(() {
    registerFallbackValue(HealthDataType.WEIGHT);
    registerFallbackValue(HealthDataUnit.KILOGRAM);
    registerFallbackValue(MealType.UNKNOWN);
    registerFallbackValue(DateTime(2000));
  });

  setUp(() {
    health = _MockHealth();
    calls = [];
    Object? arg(Invocation call, String name) =>
        call.namedArguments[Symbol(name)];
    when(() => health.configure()).thenAnswer((_) async {});
    when(
      () => health.writeHealthData(
        value: any(named: 'value'),
        type: any(named: 'type'),
        startTime: any(named: 'startTime'),
        endTime: any(named: 'endTime'),
        unit: any(named: 'unit'),
        clientRecordId: any(named: 'clientRecordId'),
        clientRecordVersion: any(named: 'clientRecordVersion'),
      ),
    ).thenAnswer((call) async {
      calls.add(
        'write ${arg(call, 'value')} ${arg(call, 'unit')} '
        '${arg(call, 'clientRecordId')}',
      );
      return true;
    });
    when(
      () => health.writeMeal(
        name: any(named: 'name'),
        mealType: any(named: 'mealType'),
        startTime: any(named: 'startTime'),
        endTime: any(named: 'endTime'),
        clientRecordId: any(named: 'clientRecordId'),
        clientRecordVersion: any(named: 'clientRecordVersion'),
        caloriesConsumed: any(named: 'caloriesConsumed'),
        protein: any(named: 'protein'),
        carbohydrates: any(named: 'carbohydrates'),
        fatTotal: any(named: 'fatTotal'),
      ),
    ).thenAnswer((call) async {
      // Slow, so that anything not waiting its turn would overtake it.
      await Future<void>.delayed(const Duration(milliseconds: 5));
      calls.add('write ${arg(call, 'clientRecordId')}');
      return true;
    });
    when(
      () => health.delete(
        type: any(named: 'type'),
        startTime: any(named: 'startTime'),
        endTime: any(named: 'endTime'),
      ),
    ).thenAnswer((call) async {
      calls.add('delete ${(arg(call, 'type')! as HealthDataType).name}');
      return true;
    });
    when(
      () => health.deleteByClientRecordId(
        dataTypeKey: any(named: 'dataTypeKey'),
        clientRecordId: any(named: 'clientRecordId'),
      ),
    ).thenAnswer((call) async {
      calls.add('delete ${arg(call, 'clientRecordId')}');
      return true;
    });
  });

  tearDown(() => debugDefaultTargetPlatformOverride = null);

  test('a new weight replaces the one of the same day', () async {
    final service = HealthService(health: health);
    final day = DateTime(2026, 7, 10, 7, 30);

    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    expect(await service.writeWeight(72.5, day), isTrue);
    expect(calls, ['write 72.5 ${HealthDataUnit.KILOGRAM} weight-2026-7-10']);

    calls.clear();
    debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
    expect(await service.writeWeight(72.5, day), isTrue);
    expect(calls.first, 'delete WEIGHT');
    expect(calls.last, startsWith('write 72.5'));
  });

  test('deleting a meal right after saving it leaves nothing behind', () async {
    final service = HealthService(health: health);
    final meal = TestData.sampleMeal(id: 'm1');

    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    service.writeMealData(meal);
    await service.deleteMeal(meal);
    expect(calls, ['write meal-m1', 'delete meal-m1']);

    calls.clear();
    debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
    service.writeMealData(meal);
    await service.deleteMeal(meal);
    expect(calls.first, 'write meal-m1');
    expect(calls.skip(1), hasLength(4));
  });

  test('a failed write does not block the next one', () async {
    final service = HealthService(health: health);
    var first = true;
    when(() => health.configure()).thenAnswer((_) async {
      if (first) {
        first = false;
        throw StateError('Health not installed');
      }
    });
    final day = DateTime(2026, 7, 10);
    expect(await service.writeWeight(72, day), isFalse);
    expect(await service.writeWeight(73, day), isTrue);
  });
}
