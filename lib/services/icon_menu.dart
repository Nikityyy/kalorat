import 'package:quick_actions/quick_actions.dart';

import '../utils/app_logger.dart';
import '../utils/platform_utils.dart';

enum IconMenuAction { quickLog, logWeight }

/// The menu of the app's icon on the home screen, opened by holding it.
/// The app itself opens on the camera, so the menu has only the other ways
/// to log.
class IconMenu {
  const IconMenu._();

  static const _actions = QuickActions();
  static bool _listening = false;
  static (String, String)? _shown;
  static void Function(IconMenuAction)? _onChosen;

  /// Shows the menu with these texts. [onChosen] is also told the entry the
  /// app was started with.
  static Future<void> show({
    required String quickLog,
    required String logWeight,
    required void Function(IconMenuAction) onChosen,
  }) async {
    if (PlatformUtils.isWeb) return;
    _onChosen = onChosen;
    if (_shown == (quickLog, logWeight)) return;
    _shown = (quickLog, logWeight);
    try {
      if (!_listening) {
        _listening = true;
        await _actions.initialize((type) {
          final action = IconMenuAction.values.asNameMap()[type];
          if (action != null) _onChosen?.call(action);
        });
      }
      await _actions.setShortcutItems([
        ShortcutItem(
          type: IconMenuAction.quickLog.name,
          localizedTitle: quickLog,
          icon: PlatformUtils.isIOS ? 'MenuQuickLog' : null,
        ),
        ShortcutItem(
          type: IconMenuAction.logWeight.name,
          localizedTitle: logWeight,
          icon: PlatformUtils.isIOS ? 'MenuWeight' : null,
        ),
      ]);
    } catch (e) {
      AppLogger.warning('IconMenu', 'Not available: $e');
    }
  }
}
