import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kalorat/widgets/app_toast.dart';

void main() {
  final haptics = <Object?>[];

  Future<void> show(WidgetTester tester, AppToastKind kind) async {
    haptics.clear();
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (call) async {
        if (call.method == 'HapticFeedback.vibrate') {
          haptics.add(call.arguments);
        }
        return null;
      },
    );
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => TextButton(
            onPressed: () => AppToast.show(context, 'Pasta logged', kind: kind),
            child: const Text('show'),
          ),
        ),
      ),
    );
    await tester.tap(find.text('show'));
    await tester.pumpAndSettle();
  }

  final toast = find.text('Pasta logged');

  testWidgets('a toast follows the finger and springs back', (tester) async {
    await show(tester, AppToastKind.info);
    final at = tester.getCenter(toast);

    final finger = await tester.startGesture(at);
    await finger.moveBy(const Offset(0, -20));
    await finger.moveBy(const Offset(0, -15));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 1));
    expect(tester.getCenter(toast).dy, lessThan(at.dy));

    await finger.moveBy(const Offset(0, 25));
    await tester.pump(const Duration(seconds: 1));
    await finger.up();
    await tester.pumpAndSettle();
    expect(tester.getCenter(toast), at);

    AppToast.dismiss();
    await tester.pumpAndSettle();
    expect(toast, findsNothing);
  });

  testWidgets('a toast pulled to its edge goes away', (tester) async {
    await show(tester, AppToastKind.info);
    await tester.drag(toast, const Offset(0, -60));
    await tester.pumpAndSettle();
    expect(toast, findsNothing);
  });

  testWidgets('a toast leaves by itself', (tester) async {
    await show(tester, AppToastKind.info);
    await tester.pump(const Duration(seconds: 3));
    await tester.pumpAndSettle();
    expect(toast, findsNothing);
  });

  testWidgets('success and failure feel different', (tester) async {
    await show(tester, AppToastKind.success);
    expect(haptics, ['HapticFeedbackType.successNotification']);
    AppToast.dismiss();
    await tester.pumpAndSettle();

    await show(tester, AppToastKind.error);
    expect(haptics, ['HapticFeedbackType.errorNotification']);
    AppToast.dismiss();
    await tester.pumpAndSettle();
  });
}
