import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kalorat/widgets/common/quiet_while_hidden.dart';
import 'package:provider/provider.dart';

void main() {
  testWidgets('a hidden page redraws later, or as soon as it is shown', (
    tester,
  ) async {
    final counter = ValueNotifier(0);
    var builds = 0;
    final page = QuietWhileHidden<ValueNotifier<int>>(
      child: Builder(
        builder: (context) {
          builds++;
          return Text('${context.watch<ValueNotifier<int>>().value}');
        },
      ),
    );
    Future<void> show(bool visible) => tester.pumpWidget(
      Directionality(
        textDirection: TextDirection.ltr,
        child: ListenableProvider<ValueNotifier<int>>.value(
          value: counter,
          child: TickerMode(enabled: visible, child: page),
        ),
      ),
    );

    await show(true);
    counter.value = 1;
    await tester.pump();
    expect(find.text('1'), findsOneWidget);

    // Hidden: several changes cost one redraw, a moment later.
    await show(false);
    builds = 0;
    counter.value = 2;
    await tester.pump();
    counter.value = 3;
    await tester.pump();
    expect(builds, 0);
    await tester.pump(QuietWhileHidden.catchUpAfter);
    await tester.pump();
    expect(builds, 1);
    expect(find.text('3'), findsOneWidget);

    // Shown again before that: it is up to date in the first frame.
    counter.value = 4;
    await show(true);
    expect(find.text('4'), findsOneWidget);
  });
}
