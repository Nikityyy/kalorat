import 'dart:math' as math;
import 'dart:ui';

/// Portrait width / height of a camera preview that reports [reported] as its
/// aspect ratio. Phones report landscape or portrait depending on timing, and
/// Safari can report 0x0 (NaN / infinity here) right after the camera
/// (re)starts, so anything unusable falls back to 9:16.
double portraitPreviewAspect(double reported) {
  if (!reported.isFinite || reported <= 0) return 9 / 16;
  return reported > 1 ? 1 / reported : reported;
}

/// Where a tap at [tapped] on a [view] lands in the camera picture that
/// covers it (like `BoxFit.cover`), as fractions of that picture. [aspect] is
/// the picture's width / height.
Offset pointInPicture(Offset tapped, Size view, double aspect) {
  final width = math.max(view.width, view.height * aspect);
  final height = width / aspect;
  return Offset(
    ((tapped.dx + (width - view.width) / 2) / width).clamp(0.0, 1.0),
    ((tapped.dy + (height - view.height) / 2) / height).clamp(0.0, 1.0),
  );
}
