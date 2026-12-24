import 'package:flutter_test/flutter_test.dart';
import 'package:kalorat/models/models.dart';
import 'package:kalorat/services/database_service.dart';
import 'package:kalorat/services/gemini_service.dart';
import 'package:kalorat/services/offline_queue_service.dart';
import 'package:mocktail/mocktail.dart';

class _MockGeminiService extends Mock implements GeminiService {}

class _QueueDatabase extends DatabaseService {
  MealModel? meal;

  @override
  List<MealModel> getPendingMeals() => meal?.isPending == true ? [meal!] : [];

  @override
  MealModel? getMealById(String mealId) => meal?.id == mealId ? meal : null;

  @override
  bool hasMeal(String mealId) => meal?.id == mealId;

  @override
  Future<MealModel> saveMeal(MealModel meal) async {
    this.meal = meal;
    return meal;
  }
}

void main() {
  test('offline queue replaces a pending meal with analyzed data', () async {
    final database = _QueueDatabase()
      ..meal = MealModel(
        id: 'pending',
        timestamp: DateTime(2026, 7, 10),
        photoPaths: const ['photo'],
        isPending: true,
      );
    final gemini = _MockGeminiService();
    when(
      () => gemini.analyzeMealStream(
        any(),
        useGrams: any(named: 'useGrams'),
        useAccurateMode: any(named: 'useAccurateMode'),
        mealContext: any(named: 'mealContext'),
      ),
    ).thenAnswer(
      (_) => Stream.value(
        const AnalysisResult({
          'meal_name': 'Soup',
          'calories': 120,
          'protein': 5,
          'carbs': 18,
          'fats': 3,
          'detected_quantity': 1,
          'detected_unit': 'serving',
        }),
      ),
    );
    final queue = OfflineQueueService(
      database,
      onlineCheck: () async => true,
      geminiFactory: (_, _) => gemini,
    );

    await queue.processQueue('key', 'en');

    expect(database.meal?.isPending, isFalse);
    expect(database.meal?.mealName, 'Soup');
    expect(database.meal?.calories, 120);
  });

  test('offline queue skips a meal claimed by a foreground analysis', () async {
    final database = _QueueDatabase()
      ..meal = MealModel(
        id: 'foreground',
        timestamp: DateTime(2026, 7, 10),
        photoPaths: const ['photo'],
        isPending: true,
        analysisStatus: 'queued',
      );
    final gemini = _MockGeminiService();
    when(
      () => gemini.analyzeMealStream(
        any(),
        useGrams: any(named: 'useGrams'),
        useAccurateMode: any(named: 'useAccurateMode'),
        mealContext: any(named: 'mealContext'),
      ),
    ).thenAnswer(
      (_) => Stream.value(
        const AnalysisResult({'meal_name': 'Soup', 'calories': 120}),
      ),
    );
    final queue = OfflineQueueService(
      database,
      onlineCheck: () async => true,
      geminiFactory: (_, _) => gemini,
    );

    expect(OfflineQueueService.claim('foreground'), isTrue);
    expect(OfflineQueueService.claim('foreground'), isFalse);
    await queue
        .processQueue('key', 'en')
        .timeout(const Duration(seconds: 2)); // must not spin
    verifyNever(
      () => gemini.analyzeMealStream(
        any(),
        useGrams: any(named: 'useGrams'),
        useAccurateMode: any(named: 'useAccurateMode'),
        mealContext: any(named: 'mealContext'),
      ),
    );
    expect(database.meal?.isPending, isTrue);

    // If the app closed mid-analysis, the next run still analyzes the meal.
    OfflineQueueService.release('foreground');
    await queue.processQueue('key', 'en');
    expect(database.meal?.mealName, 'Soup');
  });

  test('a meal deleted while it is analysed stays deleted', () async {
    final database = _QueueDatabase()
      ..meal = MealModel(
        id: 'deleted',
        timestamp: DateTime(2026, 7, 10),
        photoPaths: const ['photo'],
        isPending: true,
      );
    final gemini = _MockGeminiService();
    when(
      () => gemini.analyzeMealStream(
        any(),
        useGrams: any(named: 'useGrams'),
        useAccurateMode: any(named: 'useAccurateMode'),
        mealContext: any(named: 'mealContext'),
      ),
    ).thenAnswer((_) async* {
      // The user swipes the meal away while the answer is written.
      database.meal = null;
      yield const AnalysisResult({'meal_name': 'Soup', 'calories': 120});
    });
    var processed = 0;
    await OfflineQueueService(
      database,
      onlineCheck: () async => true,
      geminiFactory: (_, _) => gemini,
    ).processQueue('key', 'en', onMealProcessed: (_) async => processed++);

    expect(database.meal, isNull);
    expect(processed, 0);
  });

  group('after a failed analysis', () {
    Future<(MealModel, DateTime?)> analyse(
      Object error, {
      int times = 1,
    }) async {
      final database = _QueueDatabase()
        ..meal = MealModel(
          id: 'failing',
          timestamp: DateTime(2026, 7, 10),
          photoPaths: const ['photo'],
          isPending: true,
        );
      final gemini = _MockGeminiService();
      when(
        () => gemini.analyzeMealStream(
          any(),
          useGrams: any(named: 'useGrams'),
          useAccurateMode: any(named: 'useAccurateMode'),
          mealContext: any(named: 'mealContext'),
        ),
      ).thenAnswer((_) => Stream.error(error));
      final queue = OfflineQueueService(
        database,
        onlineCheck: () async => true,
        geminiFactory: (_, _) => gemini,
      );
      DateTime? next;
      for (var i = 0; i < times; i++) {
        next = await queue.processQueue('key', 'en');
        // Its pause is over.
        database.meal = database.meal!.copyWith(analysisNextRetryAt: null);
      }
      return (database.meal!, next);
    }

    test('a lost connection never gives the meal up', () async {
      final (meal, next) = await analyse(
        GeminiError(GeminiErrorType.networkError, 'No connection'),
        times: 12,
      );
      expect(meal.analysisStatus, 'retrying');
      expect(
        next!.difference(DateTime.now().toUtc()),
        lessThanOrEqualTo(OfflineQueueService.maxRetryPause),
      );
    });

    test('a spent daily quota waits until it is back', () async {
      final back = DateTime.now().toUtc().add(const Duration(hours: 9));
      final (meal, next) = await analyse(
        GeminiError(GeminiErrorType.rateLimited, 'Quota', retryAt: back),
        times: 5,
      );
      expect(meal.analysisStatus, 'retrying');
      expect(next, back);
    });

    test('an unreadable answer is tried three times', () async {
      final error = GeminiError(GeminiErrorType.parseError, 'Unreadable');
      expect((await analyse(error, times: 2)).$1.analysisStatus, 'retrying');
      expect((await analyse(error, times: 3)).$1.analysisStatus, 'failed');
    });

    test('a photo without food is not sent again', () async {
      final (meal, next) = await analyse(
        GeminiError(GeminiErrorType.noFood, 'No food'),
      );
      expect(meal.analysisStatus, 'failed');
      expect(next, isNull);
    });
  });
}
