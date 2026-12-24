import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:kalorat/models/models.dart';
import 'package:kalorat/services/sync_service.dart';

void main() {
  group('activity level conflict resolution', () {
    final lastSync = DateTime.utc(2026, 7, 10, 10);

    test('keeps a guest user\'s local selection during account linking', () {
      expect(
        shouldUseCloudActivityLevel(
          localUserIsGuest: true,
          localLastSyncTimestamp: null,
          cloudProfileUpdatedAt: DateTime.utc(2026, 7, 11),
        ),
        isFalse,
      );
    });

    test('keeps local selection when the cloud profile predates last sync', () {
      expect(
        shouldUseCloudActivityLevel(
          localUserIsGuest: false,
          localLastSyncTimestamp: lastSync,
          cloudProfileUpdatedAt: lastSync.subtract(const Duration(seconds: 1)),
        ),
        isFalse,
      );
    });

    test('uses cloud selection when profile changed after last sync', () {
      expect(
        shouldUseCloudActivityLevel(
          localUserIsGuest: false,
          localLastSyncTimestamp: lastSync,
          cloudProfileUpdatedAt: lastSync.add(const Duration(seconds: 1)),
        ),
        isTrue,
      );
    });

    test(
      'uses cloud value for established local accounts without sync time',
      () {
        expect(
          shouldUseCloudActivityLevel(
            localUserIsGuest: false,
            localLastSyncTimestamp: null,
            cloudProfileUpdatedAt: lastSync,
          ),
          isTrue,
        );
      },
    );
  });

  test('conflicts use strict last-write-wins semantics', () {
    final current = DateTime.utc(2026, 7, 10, 10);

    expect(
      shouldReplaceVersion(current.add(const Duration(seconds: 1)), current),
      isTrue,
    );
    expect(shouldReplaceVersion(current, current), isFalse);
    expect(
      shouldReplaceVersion(
        current.subtract(const Duration(seconds: 1)),
        current,
      ),
      isFalse,
    );
  });

  group('idsNeedingDownload', () {
    final local = {
      'same': DateTime.utc(2026, 7, 10, 10),
      'older': DateTime.utc(2026, 7, 10, 9),
      'newer': DateTime.utc(2026, 7, 10, 11),
    };
    Map<String, dynamic> row(String id, DateTime? updatedAt) => {
      'id': id,
      'updated_at': updatedAt?.toIso8601String(),
    };

    test('downloads only rows that are new or changed in the cloud', () {
      final ids = idsNeedingDownload([
        row('same', DateTime.utc(2026, 7, 10, 10)),
        row('older', DateTime.utc(2026, 7, 10, 10)),
        row('newer', DateTime.utc(2026, 7, 10, 10)),
        row('missing', DateTime.utc(2026, 7, 1)),
      ], (r) => local[r['id']]);
      expect(ids, ['older', 'missing']);
    });

    test('downloads a row whose cloud timestamp is unreadable', () {
      final ids = idsNeedingDownload([
        row('same', null),
      ], (r) => local[r['id']]);
      expect(ids, ['same']);
    });

    test('downloads nothing when everything is up to date', () {
      final ids = idsNeedingDownload([
        row('same', DateTime.utc(2026, 7, 10, 10)),
      ], (r) => local[r['id']]);
      expect(ids, isEmpty);
    });
  });

  group('times from the cloud', () {
    test('a meal time comes back as the clock time it was sent as', () {
      // Sent as "2026-10-25T21:36:00.000"; a column with zones answers in UTC.
      for (final answer in [
        '2026-10-25T21:36:00',
        '2026-10-25T21:36:00+00:00',
        '2026-10-25T21:36:00Z',
      ]) {
        final t = wallClock(DateTime.parse(answer));
        expect(t.isUtc, isFalse, reason: answer);
        expect([t.day, t.hour, t.minute], [25, 21, 36], reason: answer);
      }
    });

    test('a moment is UTC with or without a zone in the answer', () {
      final sent = DateTime.utc(2026, 10, 25, 20, 36);
      for (final answer in [
        '2026-10-25T20:36:00',
        '2026-10-25T20:36:00+00:00',
        sent.toIso8601String(),
      ]) {
        expect(tryParseInstant(answer), sent, reason: answer);
      }
      expect(tryParseInstant(null), isNull);
      expect(tryParseInstant('not a date'), isNull);
    });
  });

  group('a meal in the cloud', () {
    final meal = MealModel(
      id: '1',
      timestamp: DateTime(2026, 7, 10, 12, 30),
      photoPaths: const ['photo_1'],
      mealName: 'Pasta',
      calories: 640,
      vitamins: const {'c': 12},
      analysisConfidence: 0.8,
      analysisNote: 'Sauce guessed',
      caloriesMin: 560,
      caloriesMax: 720,
      components: const [
        MealComponent(
          name: 'Pasta',
          grams: 250,
          kcalPer100g: 150,
          proteinPer100g: 5,
          carbsPer100g: 28,
          fatsPer100g: 2,
        ),
      ],
      updatedAt: DateTime.utc(2026, 7, 10, 11),
    );
    // As it travels: every number may come back as a whole one.
    Map<String, dynamic> row() =>
        jsonDecode(jsonEncode(mealToRow('user', meal))) as Map<String, dynamic>;

    test('comes back on another device with all it had but its photo', () {
      final back = mealFromRow(row());
      expect(back.photoPaths, isEmpty);
      expect(
        back
            .copyWith(photoPaths: meal.photoPaths, updatedAt: meal.updatedAt)
            .toJson(),
        meal.toJson(),
      );
    });

    test('keeps the details of this device where the table has no columns', () {
      final old = row()
        ..removeWhere((key, _) => mealDetailColumns.contains(key));
      final back = mealFromRow(old..['calories'] = 700, local: meal);
      expect(back.calories, 700);
      expect(back.components!.single.name, 'Pasta');
      expect(back.analysisNote, 'Sauce guessed');
      expect(back.photoPaths, ['photo_1']);
    });
  });
}
