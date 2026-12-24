import 'package:flutter_test/flutter_test.dart';
import 'package:kalorat/models/meal_model.dart';

void main() {
  test('a meal survives a backup', () {
    final original = MealModel(
      id: '1',
      timestamp: DateTime(2026, 2, 6, 12, 30, 45),
      photoPaths: const ['photo_1', 'photo_2'],
      mealName: 'Pasta',
      calories: 750.5,
      protein: 30.2,
      carbs: 80.1,
      fats: 25.7,
      vitamins: const {'A': 100},
      minerals: const {'Iron': 10},
      mealContext: 'two plates',
      isPending: true,
      isManualEntry: true,
      isCalorieOverride: true,
      portionMultiplier: 3.5,
      analysisStatus: 'retrying',
      analysisNextRetryAt: DateTime.utc(2026, 2, 6, 13),
      caloriesMin: 600,
      caloriesMax: 900,
    );
    expect(MealModel.fromJson(original.toJson()).toJson(), original.toJson());
  });

  test('can explicitly clear nullable analysis state', () {
    final original = MealModel(
      id: 'test-id',
      timestamp: DateTime(2026, 2, 6),
      photoPaths: const ['/test/photo.jpg'],
      mealContext: 'old note',
      analysisError: 'old error',
      analysisStartedAt: DateTime(2026, 2, 6),
      analysisNextRetryAt: DateTime(2026, 2, 7),
      analysisNote: 'old note',
      caloriesMin: 100,
      caloriesMax: 200,
    );

    final cleared = original.copyWith(
      mealContext: null,
      analysisError: null,
      analysisStartedAt: null,
      analysisNextRetryAt: null,
      analysisNote: null,
      caloriesMin: null,
      caloriesMax: null,
    );

    expect(cleared.mealContext, isNull);
    expect(cleared.analysisError, isNull);
    expect(cleared.analysisStartedAt, isNull);
    expect(cleared.analysisNextRetryAt, isNull);
    expect(cleared.analysisNote, isNull);
    expect(cleared.caloriesMin, isNull);
    expect(cleared.caloriesMax, isNull);
  });

  test('sorts by full date before pending tie-break', () {
    final newerDone = MealModel(
      id: 'newer',
      timestamp: DateTime(2026, 7, 10, 8, 0),
      photoPaths: const [],
    );
    final olderPending = MealModel(
      id: 'older',
      timestamp: DateTime(2026, 7, 9, 23, 59),
      photoPaths: const [],
      isPending: true,
    );

    final meals = [olderPending, newerDone]..sort(compareMealsNewestFirst);

    expect(meals, [newerDone, olderPending]);
  });

  test('keeps pending first within the same shown minute', () {
    final done = MealModel(
      id: 'done',
      timestamp: DateTime(2026, 7, 9, 12, 55, 59),
      photoPaths: const [],
    );
    final pending = MealModel(
      id: 'pending',
      timestamp: DateTime(2026, 7, 9, 12, 55, 1),
      photoPaths: const [],
      isPending: true,
    );

    final meals = [done, pending]..sort(compareMealsNewestFirst);

    expect(meals, [pending, done]);
  });

  test('handles null/missing fields with defaults', () {
    final json = {'timestamp': '2026-02-06T12:00:00.000'};

    final meal = MealModel.fromJson(json);

    expect(meal.id, isNotEmpty);
    expect(meal.mealName, '');
    expect(meal.calories, 0);
    expect(meal.protein, 0);
    expect(meal.isPending, false);
    expect(meal.portionMultiplier, 1.0);
  });

  test('handles integer values by converting to double', () {
    final json = {
      'timestamp': '2026-02-06T12:00:00.000',
      'calories': 500, // int, not double
      'protein': 25,
      'carbs': 50,
      'fats': 15,
    };

    final meal = MealModel.fromJson(json);

    expect(meal.calories, 500.0);
    expect(meal.calories, isA<double>());
    expect(meal.protein, isA<double>());
  });

  test('rejects negative macros and impossible portions', () {
    expect(
      () => MealModel(
        id: 'invalid',
        timestamp: DateTime(2026, 2, 6),
        photoPaths: const [],
        protein: -1,
      ).validate(),
      throwsFormatException,
    );
    expect(
      () => MealModel(
        id: 'invalid-portion',
        timestamp: DateTime(2026, 2, 6),
        photoPaths: const [],
        portionMultiplier: 0,
      ).validate(),
      throwsFormatException,
    );
  });
}
