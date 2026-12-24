import 'package:home_widget/home_widget.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import '../utils/platform_utils.dart';

class WidgetService {
  static const String androidWidgetName = 'KaloratWidgetProvider';
  static const String androidMediumWidgetName = 'KaloratWidgetMediumProvider';

  /// The widget's `kind` in ios/KaloratWidget/KaloratWidget.swift.
  static const String iosWidgetName = 'KaloratWidget';
  static const String iosCaloriesWidgetName = 'KaloratCalories';

  /// Tells the name of the iOS app group, see ios/Shared/AppGroup.swift.
  static const _appGroup = MethodChannel('kalorat/app_group');

  static Future<void> initialize() async {
    if (!PlatformUtils.isIOS) return;

    try {
      final group = await _appGroup.invokeMethod<String>('identifier');
      if (group != null) await HomeWidget.setAppGroupId(group);
    } catch (e) {
      debugPrint('Error initializing home_widget: $e');
    }
  }

  /// Saves the streak and today's calories for the widgets, which work out
  /// themselves what they mean today: a day may pass without the app being
  /// opened. [lastDay] is the last day the streak counts, [today] the day
  /// [eaten] belongs to.
  static Future<void> updateWidgetData({
    required int streak,
    required DateTime lastDay,
    required DateTime today,
    required int eaten,
    required int target,
    required int dayStartHour,
    required String language,
  }) async {
    if (PlatformUtils.isWeb) return;

    try {
      await Future.wait([
        HomeWidget.saveWidgetData<int>('streak_count', streak),
        HomeWidget.saveWidgetData<String>('last_day', _day(lastDay)),
        HomeWidget.saveWidgetData<String>('eaten_day', _day(today)),
        HomeWidget.saveWidgetData<int>('eaten', eaten),
        HomeWidget.saveWidgetData<int>('target', target),
        HomeWidget.saveWidgetData<int>('day_start_hour', dayStartHour),
        HomeWidget.saveWidgetData<String>('language', language),
      ]);
      await HomeWidget.updateWidget(
        name: androidWidgetName,
        iOSName: iosWidgetName,
      );
      if (PlatformUtils.isAndroid) {
        await HomeWidget.updateWidget(name: androidMediumWidgetName);
      } else {
        await HomeWidget.updateWidget(iOSName: iosCaloriesWidgetName);
      }
    } catch (e) {
      debugPrint('Error updating widget: $e');
    }
  }

  static String _day(DateTime day) => day.toIso8601String().split('T').first;
}
