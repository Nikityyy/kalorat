import 'package:camera/camera.dart';
import 'package:flutter/material.dart';

import '../../theme/app_theme.dart';
import '../../utils/camera_preview.dart';
import '../../utils/platform_utils.dart';
import 'camera_session.dart';

/// The live picture of [session], filling its box, with tap to focus and
/// pinch to zoom.
class CameraPreviewArea extends StatefulWidget {
  final CameraSession session;
  final CameraController controller;

  /// Set to true while two fingers pinch, so the tab pager does not take the
  /// gesture.
  final ValueNotifier<bool>? pagingLock;

  /// Told the size of the preview whenever it is laid out.
  final ValueChanged<Size> onLayout;

  const CameraPreviewArea({
    super.key,
    required this.session,
    required this.controller,
    required this.onLayout,
    this.pagingLock,
  });

  @override
  State<CameraPreviewArea> createState() => _CameraPreviewAreaState();
}

class _CameraPreviewAreaState extends State<CameraPreviewArea> {
  // Pinch zoom is read from raw pointers instead of a ScaleGestureRecognizer:
  // that recognizer also takes one-finger drags, which would stop the tab
  // pager from ever seeing a swipe over the camera.
  final Map<int, Offset> _fingers = {};
  double? _pinchStart;

  double _fingersApart() {
    final [a, b, ...] = _fingers.values.toList();
    return (a - b).distance;
  }

  void _down(PointerDownEvent event) {
    _fingers[event.pointer] = event.position;
    if (_fingers.length < 2 || _pinchStart != null) return;
    widget.pagingLock?.value = true;
    _pinchStart = _fingersApart();
    widget.session.startPinch();
  }

  void _move(PointerMoveEvent event) {
    if (!_fingers.containsKey(event.pointer)) return;
    _fingers[event.pointer] = event.position;
    final start = _pinchStart;
    if (start != null && start > 0 && _fingers.length >= 2) {
      widget.session.pinch(_fingersApart() / start);
    }
  }

  void _up(PointerEvent event) {
    _fingers.remove(event.pointer);
    if (_fingers.length >= 2) return;
    widget.pagingLock?.value = false;
    if (_pinchStart == null) return;
    _pinchStart = null;
    widget.session.endPinch();
  }

  void _focus(Offset tapped, Size view, double aspect) {
    if (_fingers.length > 1) return;
    widget.session.focus(pointInPicture(tapped, view, aspect), at: tapped);
  }

  @override
  Widget build(BuildContext context) {
    final controller = widget.controller;
    final aspect = portraitPreviewAspect(controller.value.aspectRatio);
    final focusedAt = widget.session.focusedAt;
    final zoom = widget.session.shownZoom;
    return LayoutBuilder(
      builder: (context, constraints) {
        final view = constraints.biggest;
        widget.onLayout(view);
        return Listener(
          onPointerDown: _down,
          onPointerMove: _move,
          onPointerUp: _up,
          onPointerCancel: _up,
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTapDown: (d) => _focus(d.localPosition, view, aspect),
            child: ClipRect(
              child: Stack(
                children: [
                  SizedBox.expand(
                    child: PlatformUtils.isWeb
                        // The video element covers its box itself
                        // (object-fit: cover), whatever size the browser
                        // reports for the stream.
                        ? controller.buildPreview()
                        : FittedBox(
                            fit: BoxFit.cover,
                            child: SizedBox(
                              width: view.width,
                              height: view.width / aspect,
                              child: CameraPreview(controller),
                            ),
                          ),
                  ),
                  if (focusedAt != null)
                    Positioned(
                      left: focusedAt.dx - 34,
                      top: focusedAt.dy - 34,
                      child: IgnorePointer(
                        child: Container(
                          width: 68,
                          height: 68,
                          decoration: BoxDecoration(
                            border: Border.all(color: Colors.white, width: 2),
                            borderRadius: BorderRadius.circular(34),
                          ),
                        ),
                      ),
                    ),
                  if (zoom != null) _ZoomLabel(zoom),
                ],
              ),
            ),
          ),
        );
      },
    );
  }
}

class _ZoomLabel extends StatelessWidget {
  final double zoom;
  const _ZoomLabel(this.zoom);

  @override
  Widget build(BuildContext context) => Positioned(
    top: MediaQuery.paddingOf(context).top + 78,
    left: 0,
    right: 0,
    child: IgnorePointer(
      child: Center(
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
          decoration: BoxDecoration(
            color: Colors.black.withValues(alpha: 0.45),
            borderRadius: BorderRadius.circular(AppTheme.borderRadius),
          ),
          child: Text(
            '${zoom.toStringAsFixed(1)}x',
            style: const TextStyle(
              color: Colors.white,
              fontWeight: FontWeight.w700,
            ),
          ),
        ),
      ),
    ),
  );
}
