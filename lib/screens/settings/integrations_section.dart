import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../extensions/l10n_extension.dart';
import '../../l10n/app_localizations.dart';
import '../../models/models.dart';
import '../../providers/app_provider.dart';
import '../../services/gemini_service.dart';
import '../../theme/app_typography.dart';
import '../../utils/platform_utils.dart';
import '../../widgets/app_toast.dart';
import 'settings_widgets.dart';

/// Gemini, which analyses the meals, and the phone's health app.
class IntegrationsSection extends StatefulWidget {
  final UserModel user;

  const IntegrationsSection({super.key, required this.user});

  @override
  State<IntegrationsSection> createState() => _IntegrationsSectionState();
}

class _IntegrationsSectionState extends State<IntegrationsSection> {
  /// Saves the key and tells whether Google takes it. The page may already be
  /// closing, so nothing is looked up from its context.
  Future<void> _saveKey(
    AppProvider provider,
    AppLocalizations l10n,
    String key,
  ) async {
    await provider.updateUser(apiKey: key);
    if (key.isEmpty) return;
    final status = await GeminiService(apiKey: key).validateApiKey(key);
    if (!mounted) return;
    final (message, kind) = switch (status) {
      ApiKeyStatus.valid => (l10n.apiKeyWorks, AppToastKind.success),
      ApiKeyStatus.invalid => (l10n.invalidApiKeyError, AppToastKind.error),
      ApiKeyStatus.unreachable => (l10n.apiKeyUnreachable, AppToastKind.error),
    };
    AppToast.show(context, message, kind: kind);
  }

  Future<void> _setHealth(bool on) async {
    final l10n = context.l10n;
    final provider = context.read<AppProvider>();
    if (!on) return provider.updateUser(healthSyncEnabled: false);
    final granted = await provider.healthService.requestPermissions();
    if (granted) await provider.updateUser(healthSyncEnabled: true);
    if (!mounted) return;
    AppToast.show(
      context,
      granted ? l10n.healthConnected : l10n.healthConnectionFailed,
      kind: granted ? AppToastKind.success : AppToastKind.error,
    );
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final provider = context.read<AppProvider>();
    final user = widget.user;

    return SettingsSection(
      title: l10n.integrations,
      rows: [
        Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            SettingsField(
              label: l10n.geminiApiKeyLabel,
              value: provider.apiKey,
              secret: true,
              onSave: (key) {
                _saveKey(provider, l10n, key);
                return true;
              },
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
              child: Text(l10n.apiKeyInfo, style: AppTypography.meta),
            ),
          ],
        ),
        // Only the installed app reaches the health app.
        if (!PlatformUtils.isWeb) ...[
          SettingsSwitch(
            title: l10n.syncWith(PlatformUtils.healthAppName),
            subtitle: user.healthSyncEnabled
                ? l10n.connected
                : l10n.disconnected,
            value: user.healthSyncEnabled,
            onChanged: _setHealth,
          ),
          if (user.healthSyncEnabled) ...[
            SettingsSwitch(
              title: l10n.syncMeals,
              value: user.syncMealsToHealth,
              onChanged: (v) => provider.updateUser(syncMealsToHealth: v),
            ),
            SettingsSwitch(
              title: l10n.syncWeight,
              value: user.syncWeightToHealth,
              onChanged: (v) => provider.updateUser(syncWeightToHealth: v),
            ),
          ],
        ],
      ],
    );
  }
}
