import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../extensions/l10n_extension.dart';
import '../../models/models.dart';
import '../../providers/app_provider.dart';
import '../../services/notification_service.dart';
import '../../theme/app_colors.dart';
import '../../theme/app_typography.dart';
import '../../utils/app_status.dart';
import '../../utils/app_version.dart';
import '../../utils/platform_utils.dart';
import '../../widgets/app_toast.dart';
import '../../widgets/common/segmented_tabs.dart';
import '../privacy_policy_screen.dart';
import 'account_section.dart';
import 'integrations_section.dart';
import 'profile_section.dart';
import 'settings_widgets.dart';

/// Everything here is saved as it is changed.
class SettingsScreen extends StatelessWidget {
  const SettingsScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final provider = context.watch<AppProvider>();
    final user = provider.user;
    if (user == null) {
      return Center(child: CircularProgressIndicator(color: AppColors.primary));
    }
    final l10n = context.l10n;

    return Scaffold(
      backgroundColor: AppColors.canvas,
      appBar: AppBar(
        title: Text(
          l10n.settings,
          style: const TextStyle(fontWeight: FontWeight.bold),
        ),
        centerTitle: true,
        backgroundColor: Colors.transparent,
      ),
      body: ListView(
        physics: const AlwaysScrollableScrollPhysics(),
        keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
        padding: EdgeInsets.fromLTRB(
          20,
          12,
          20,
          24 + MediaQuery.paddingOf(context).bottom,
        ),
        children: [
          ProfileSection(user: user),
          _preferences(context, provider, user),
          if (PlatformUtils.isWeb)
            if (provider.appBadgeSupported) _appBadge(context, provider),
          if (!PlatformUtils.isWeb) _reminders(context, provider, user),
          IntegrationsSection(user: user),
          AccountSection(user: user),
          SettingsSection(
            title: l10n.legal,
            rows: [
              SettingsAction(
                icon: Icons.privacy_tip_outlined,
                title: l10n.privacyPolicy,
                opensPage: true,
                onTap: () => Navigator.of(context).push(
                  MaterialPageRoute<void>(
                    builder: (_) => const PrivacyPolicyScreen(),
                  ),
                ),
              ),
            ],
          ),
          if (provider.updateAvailable)
            TextButton(
              onPressed: provider.performUpdate,
              child: Text('${l10n.updateReady} ${l10n.reloadButton}'),
            ),
          SelectableText(
            [
              '${l10n.appVersion} ${AppVersion.label}',
              if (AppVersion.shortCommit.isNotEmpty) AppVersion.shortCommit,
            ].join(' · '),
            textAlign: TextAlign.center,
            style: AppTypography.number(size: 13, color: AppColors.ink3),
          ),
        ],
      ),
    );
  }

  Widget _preferences(
    BuildContext context,
    AppProvider provider,
    UserModel user,
  ) {
    final l10n = context.l10n;
    const modes = [ThemeMode.system, ThemeMode.light, ThemeMode.dark];
    return SettingsSection(
      title: l10n.preferences,
      rows: [
        Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            spacing: 8,
            children: [
              Text(l10n.themeTitle, style: AppTypography.body),
              SegmentedTabs(
                labels: [l10n.themeSystem, l10n.themeLight, l10n.themeDark],
                selected: modes.indexOf(provider.themeMode),
                onChanged: (i) => provider.setThemeMode(modes[i]),
              ),
            ],
          ),
        ),
        SettingsSwitch(
          title: l10n.gramModeTitle,
          subtitle: l10n.gramModeSubtitle,
          value: user.useGramsByDefault,
          onChanged: (v) => provider.updateUser(useGramsByDefault: v),
        ),
        SettingsSwitch(
          title: l10n.accurateModeTitle,
          subtitle: l10n.accurateModeSubtitle,
          value: user.useAccurateMode,
          onChanged: (v) => provider.updateUser(useAccurateMode: v),
        ),
        SettingsPicker(
          title: l10n.dayStartsAt,
          subtitle: l10n.dayStartsAtHint,
          options: {
            for (var hour = 0; hour < 7; hour++)
              hour: '${'$hour'.padLeft(2, '0')}:00',
          },
          value: user.dayStartHour,
          onChanged: (v) => provider.updateUser(dayStartHour: v),
        ),
      ],
    );
  }

  Widget _reminders(
    BuildContext context,
    AppProvider provider,
    UserModel user,
  ) {
    final l10n = context.l10n;

    /// Turning a reminder on asks for the permission it needs.
    Future<void> set(bool on, void Function() save) async {
      if (!on || await NotificationService().requestPermissions()) {
        return save();
      }
      if (!context.mounted) return;
      AppToast.show(context, l10n.grantPermission, kind: AppToastKind.error);
    }

    return SettingsSection(
      title: l10n.notifications,
      rows: [
        SettingsSwitch(
          title: l10n.mealReminders,
          value: user.mealRemindersEnabled,
          onChanged: (v) =>
              set(v, () => provider.updateUser(mealRemindersEnabled: v)),
        ),
        SettingsSwitch(
          title: l10n.weightReminders,
          value: user.weightRemindersEnabled,
          onChanged: (v) =>
              set(v, () => provider.updateUser(weightRemindersEnabled: v)),
        ),
      ],
    );
  }

  /// The web has no reminders, only a count on the app's icon.
  Widget _appBadge(BuildContext context, AppProvider provider) {
    final l10n = context.l10n;
    return SettingsSection(
      title: l10n.notifications,
      rows: [
        SettingsSwitch(
          title: l10n.appBadge,
          subtitle: l10n.appBadgeHint,
          value: provider.appBadgeEnabled,
          onChanged: (v) async {
            final permission = await provider.setAppBadgeEnabled(v);
            if (!v || permission == BadgePermission.granted) return;
            if (!context.mounted) return;
            AppToast.show(
              context,
              l10n.appBadgeDenied,
              kind: AppToastKind.error,
            );
          },
        ),
      ],
    );
  }
}
