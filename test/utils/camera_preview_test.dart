import 'dart:ui';

import 'package:flutter_test/flutter_test.dart';
import 'package:kalorat/utils/camera_preview.dart';

void main() {
  group('portraitPreviewAspect', () {
    test('keeps portrait ratios and inverts landscape ones', () {
      expect(portraitPreviewAspect(0.75), 0.75);
      expect(portraitPreviewAspect(4 / 3), closeTo(0.75, 1e-9));
      expect(portraitPreviewAspect(16 / 9), closeTo(9 / 16, 1e-9));
      expect(portraitPreviewAspect(1), 1);
    });

    test('falls back to 9:16 for values a browser can report at start', () {
      for (final bad in [
        0.0,
        -1.0,
        double.nan,
        double.infinity,
        double.negativeInfinity,
        0 / 0,
      ]) {
        expect(portraitPreviewAspect(bad), 9 / 16, reason: '$bad');
      }
    });
  });

  test('a tap lands on the same spot of the picture behind it', () {
    const view = Size(400, 600);
    // A 9:16 picture is taller than the view: its top and bottom are cut.
    expect(pointInPicture(const Offset(200, 300), view, 9 / 16).dx, 0.5);
    expect(
      pointInPicture(Offset.zero, view, 9 / 16).dy,
      closeTo((400 / (9 / 16) - 600) / 2 / (400 / (9 / 16)), 1e-9),
    );
    // A square picture is wider: its sides are cut.
    expect(
      pointInPicture(Offset.zero, view, 1),
      offsetMoreOrLessEquals(const Offset(1 / 6, 0)),
    );
  });
}
