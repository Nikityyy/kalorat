import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart';

import '../theme/app_colors.dart';
import '../theme/app_theme.dart';
import '../theme/app_typography.dart';
import '../utils/haptics.dart';

enum AppToastKind { info, success, error }

/// A short message that never blocks: it floats at the top, covers no
/// controls (pass [top] to keep it clear of a screen's own top buttons, or
/// [bottom] on a screen whose content starts at the very top),
/// disappears by itself, follows the finger and goes away on a tap or a swipe
/// to its edge. Only one is shown at a time. It lives in the root overlay, so it survives navigation.
class AppToast {
  const AppToast._();

  static OverlayEntry? _entry;
  static GlobalKey<_ToastViewState>? _view;
  static Timer? _timer;

  static void show(
    BuildContext context,
    String message, {
    AppToastKind kind = AppToastKind.info,
    Duration? duration,
    String? actionLabel,
    VoidCallback? onAction,
    double? top,
    double? bottom,
  }) {
    final overlay = Overlay.maybeOf(context, rootOverlay: true);
    if (overlay == null || message.trim().isEmpty) return;
    final before = _entry;
    if (before != null) _remove(before);
    switch (kind) {
      case AppToastKind.success:
        Haptics.success();
      case AppToastKind.error:
        Haptics.error();
      case AppToastKind.info:
        break;
    }

    final key = GlobalKey<_ToastViewState>();
    final topOffset = top ?? MediaQuery.paddingOf(context).top + 12;
    final fromBottom = top == null ? bottom : null;
    late final OverlayEntry entry;
    entry = OverlayEntry(
      builder: (_) => _ToastView(
        key: key,
        message: message,
        kind: kind,
        top: topOffset,
        bottom: fromBottom,
        actionLabel: actionLabel,
        onAction: onAction,
        onGone: () => _remove(entry),
      ),
    );
    _entry = entry;
    _view = key;
    overlay.insert(entry);
    // VoiceOver reads a live region when its text changes, not when it
    // appears with its text, so the message is announced instead.
    final view = View.maybeOf(context);
    if (view != null) {
      SemanticsService.sendAnnouncement(
        view,
        actionLabel == null ? message : '$message. $actionLabel',
        Directionality.maybeOf(context) ?? TextDirection.ltr,
      );
    }
    _timer = Timer(
      duration ??
          (actionLabel == null
              ? const Duration(seconds: 3)
              : const Duration(seconds: 8)),
      () => key.currentState?.leave(),
    );
  }

  static void dismiss() => _view?.currentState?.leave();

  static void _remove(OverlayEntry entry) {
    if (_entry == entry) {
      _timer?.cancel();
      _timer = null;
      _entry = null;
      _view = null;
    }
    if (entry.mounted) entry.remove();
  }
}

class _ToastView extends StatefulWidget {
  final String message;
  final AppToastKind kind;
  final double top;

  /// Set: the toast sits this far above the bottom instead, for screens
  /// whose content starts at the very top.
  final double? bottom;
  final String? actionLabel;
  final VoidCallback? onAction;

  /// Called once the toast has left the screen.
  final VoidCallback onGone;

  const _ToastView({
    super.key,
    required this.message,
    required this.kind,
    required this.top,
    required this.bottom,
    required this.actionLabel,
    required this.onAction,
    required this.onGone,
  });

  @override
  State<_ToastView> createState() => _ToastViewState();
}

class _ToastViewState extends State<_ToastView>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 220),
    reverseDuration: const Duration(milliseconds: 160),
  )..forward();

  /// How far a finger has pulled the toast towards its edge.
  double _pull = 0;
  bool _held = false;
  bool _leaving = false;

  void leave() {
    if (_leaving || !mounted) return;
    setState(() => _leaving = true);
    if (MediaQuery.disableAnimationsOf(context)) return widget.onGone();
    _controller.reverse().whenComplete(widget.onGone);
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  Color get _accent => switch (widget.kind) {
    AppToastKind.success => AppColors.primary,
    AppToastKind.error => AppColors.signalRed,
    AppToastKind.info => AppColors.border,
  };

  IconData? get _icon => switch (widget.kind) {
    AppToastKind.success => Icons.check_circle,
    AppToastKind.error => Icons.error,
    AppToastKind.info => null,
  };

  @override
  Widget build(BuildContext context) {
    final reduceMotion = MediaQuery.disableAnimationsOf(context);
    final curved = CurvedAnimation(
      parent: _controller,
      curve: Curves.easeOutCubic,
    );
    final icon = _icon;

    Widget toast = Material(
      color: AppColors.canvas,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(AppTheme.borderRadius),
        side: BorderSide(color: _accent, width: 1),
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (icon != null) ...[
              Icon(icon, size: 18, color: _accent),
              const SizedBox(width: 10),
            ],
            Flexible(
              child: Text(
                widget.message,
                style: TextStyle(
                  fontFamily: AppTypography.outfit,
                  fontSize: 14,
                  fontWeight: FontWeight.w500,
                  color: AppColors.text,
                  height: 1.3,
                ),
              ),
            ),
            if (widget.actionLabel != null) ...[
              const SizedBox(width: 12),
              InkWell(
                onTap: () {
                  leave();
                  widget.onAction?.call();
                },
                borderRadius: BorderRadius.circular(8),
                child: ConstrainedBox(
                  constraints: const BoxConstraints(minHeight: 44),
                  child: Center(
                    widthFactor: 1,
                    child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 6),
                      child: Text(
                        widget.actionLabel!,
                        style: TextStyle(
                          fontFamily: AppTypography.outfit,
                          fontSize: 14,
                          fontWeight: FontWeight.w700,
                          color: AppColors.primary,
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ],
          ],
        ),
      ),
    );

    final atBottom = widget.bottom != null;
    toast = GestureDetector(
      onTap: leave,
      onVerticalDragUpdate: (details) => setState(() {
        _held = true;
        final pull = _pull + details.delta.dy;
        // Away from its edge it gives way only a little.
        final away = atBottom ? pull < 0 : pull > 0;
        _pull += away ? details.delta.dy * 0.2 : details.delta.dy;
      }),
      onVerticalDragEnd: (details) {
        final edge = atBottom ? 1 : -1;
        final velocity = (details.primaryVelocity ?? 0) * edge;
        if (velocity > 100 || _pull * edge > 24) {
          leave();
        } else {
          setState(() {
            _held = false;
            _pull = 0;
          });
        }
      },
      onVerticalDragCancel: () => setState(() {
        _held = false;
        _pull = 0;
      }),
      child: AnimatedContainer(
        duration: Duration(milliseconds: _held ? 0 : 220),
        curve: Curves.easeOutBack,
        transform: Matrix4.translationValues(0, _pull, 0),
        child: toast,
      ),
    );
    // Announced when shown (see AppToast.show); a live region on top would
    // be read twice where screen readers do read it.
    toast = Semantics(container: true, child: toast);
    toast = reduceMotion
        ? toast
        : FadeTransition(
            opacity: curved,
            child: SlideTransition(
              position: Tween<Offset>(
                begin: Offset(0, atBottom ? 0.4 : -0.4),
                end: Offset.zero,
              ).animate(curved),
              child: toast,
            ),
          );

    return Positioned(
      top: atBottom ? null : widget.top,
      bottom: widget.bottom,
      left: 16,
      right: 16,
      child: Align(
        alignment: Alignment.topCenter,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 420),
          child: IgnorePointer(ignoring: _leaving, child: toast),
        ),
      ),
    );
  }
}
