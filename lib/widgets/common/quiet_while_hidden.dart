import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:provider/provider.dart';

/// Holds back the changes of [T] from a page that is not on screen (another
/// tab, or behind an opened page), so that saving a meal does not also have
/// to redraw every page nobody sees. The page catches up shortly after, or at
/// once when it is shown.
class QuietWhileHidden<T extends Listenable> extends StatefulWidget {
  final Widget child;

  const QuietWhileHidden({super.key, required this.child});

  /// How long after the last change a hidden page catches up.
  static const catchUpAfter = Duration(milliseconds: 600);

  @override
  State<QuietWhileHidden<T>> createState() => _QuietWhileHiddenState<T>();
}

class _QuietWhileHiddenState<T extends Listenable>
    extends State<QuietWhileHidden<T>> {
  bool _visible = true;
  VoidCallback? _redraw;
  Timer? _catchUp;

  void _onChange() {
    if (_visible) {
      _redraw?.call();
    } else {
      _catchUp?.cancel();
      _catchUp = Timer(QuietWhileHidden.catchUpAfter, _flush);
    }
  }

  void _flush() {
    _catchUp?.cancel();
    _catchUp = null;
    _redraw?.call();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // Hidden tabs and covered pages have their animations switched off.
    _visible = TickerMode.valuesOf(context).enabled;
    if (_visible && _catchUp != null) _flush();
  }

  @override
  void dispose() {
    _catchUp?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => InheritedProvider<T>.value(
    value: context.read<T>(),
    startListening: (element, value) {
      _redraw = element.markNeedsNotifyDependents;
      value.addListener(_onChange);
      return () {
        _redraw = null;
        value.removeListener(_onChange);
      };
    },
    child: widget.child,
  );
}
