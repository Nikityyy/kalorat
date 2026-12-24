import 'package:flutter_test/flutter_test.dart';
import 'package:kalorat/models/weight_model.dart';

void main() {
  test('a weight survives a backup, with or without a note', () {
    for (final note in [null, 'after sport']) {
      final original = WeightModel(
        date: DateTime(2026, 2, 6, 8, 30),
        weight: 75.5,
        note: note,
      );
      final restored = WeightModel.fromJson(original.toJson());
      expect(restored.toJson(), original.toJson());
    }
  });

  test('a whole number from a backup is a weight too', () {
    final weight = WeightModel.fromJson({
      'date': '2026-02-06T00:00:00.000',
      'weight': 75,
    });
    expect(weight.weight, 75.0);
  });

  test('rejects weights no person has', () {
    for (final weight in [11.0, 700.0]) {
      expect(
        () =>
            WeightModel(date: DateTime(2026, 2, 6), weight: weight).validate(),
        throwsFormatException,
      );
    }
  });
}
