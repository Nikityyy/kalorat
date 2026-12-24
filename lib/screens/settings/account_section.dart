import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';
import 'package:share_plus/share_plus.dart';

import '../../extensions/l10n_extension.dart';
import '../../models/models.dart';
import '../../providers/app_provider.dart';
import '../../services/auth_service.dart';
import '../../utils/app_logger.dart';
import '../../utils/backup_export.dart';
import '../../widgets/app_toast.dart';
import '../../widgets/common/adaptive.dart';
import 'settings_widgets.dart';

/// The account behind the cloud sync, and the user's data as files.
class AccountSection extends StatefulWidget {
  final UserModel user;

  const AccountSection({super.key, required this.user});

  @override
  State<AccountSection> createState() => _AccountSectionState();
}

class _AccountSectionState extends State<AccountSection> {
  final _auth = AuthService();

  /// The action that runs, by its title.
  String? _running;

  AppProvider get _provider => context.read<AppProvider>();

  void _toast(String message, {bool failed = false}) {
    if (!mounted) return;
    AppToast.show(
      context,
      message,
      kind: failed ? AppToastKind.error : AppToastKind.success,
    );
  }

  /// Runs what the row [title] does; says [failure] if it does not work.
  Future<void> _run(
    String title,
    String failure,
    Future<void> Function() action,
  ) async {
    setState(() => _running = title);
    try {
      await action();
    } catch (e) {
      AppLogger.error('Settings', '$title failed', e);
      _toast(failure, failed: true);
    } finally {
      if (mounted) setState(() => _running = null);
    }
  }

  /// False when the user gave up, or the browser leaves for Google's page.
  Future<bool> _signIn(AppProvider provider) async {
    final account = await _auth.signInWithGoogle();
    if (account == null) return false;
    await provider.signedIn(account);
    return true;
  }

  Future<void> _sync(AppProvider provider, String done) async {
    if (!await _auth.refreshSession() && !await _signIn(provider)) return;
    await provider.syncService.syncNow();
    provider.reloadFromDatabase();
    _toast(done);
  }

  Future<void> _logOut() async {
    final l10n = context.l10n;
    final provider = _provider;
    final sure = await showConfirmDialog(
      context,
      title: l10n.logOut,
      message: l10n.logOutConfirm,
      confirmLabel: l10n.logOut,
      destructive: true,
    );
    if (!sure) return;
    await _run(l10n.logOut, l10n.connectionProblem, () async {
      await _auth.signOut();
      await provider.signedOut();
      _toast(l10n.loggedOut);
    });
  }

  Future<void> _deleteAccount() async {
    final l10n = context.l10n;
    final provider = _provider;
    final sure = await showConfirmDialog(
      context,
      title: l10n.deleteAccount,
      message: l10n.deleteAccountConfirm,
      confirmLabel: l10n.deleteAccount,
      destructive: true,
    );
    if (!sure) return;
    await _run(l10n.deleteAccount, l10n.connectionProblem, () async {
      await _auth.deleteAccount();
      await provider.signedOut();
      _toast(l10n.accountDeleted);
    });
  }

  Future<void> _exportReport() async {
    final l10n = context.l10n;
    final path = await _provider.exportMarkdownReport(l10n);
    if (path == null) return;
    if (path == 'web_downloaded') {
      _toast(l10n.downloadStarted);
    } else if (!path.startsWith('web_')) {
      await SharePlus.instance.share(
        ShareParams(files: [XFile(path)], text: l10n.reportShareText),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final provider = _provider;
    final user = widget.user;
    final lastSync = user.lastSyncTimestamp;
    bool busy(String title) => _running == title;

    return SettingsSection(
      title: l10n.accountAndData,
      rows: [
        SettingsAction(
          icon: user.isGuest ? Icons.person_outline : Icons.person,
          title: user.isGuest ? l10n.guestMode : user.email ?? l10n.account,
          subtitle: user.isGuest ? l10n.accountSection : null,
        ),
        if (user.isGuest)
          SettingsAction(
            icon: Icons.login,
            title: l10n.loginToSync,
            busy: busy(l10n.loginToSync),
            onTap: () =>
                _run(l10n.loginToSync, l10n.connectionProblem, () async {
                  if (await _signIn(provider)) _toast(l10n.syncComplete);
                }),
          )
        else ...[
          SettingsAction(
            icon: Icons.sync,
            title: l10n.syncData,
            subtitle: lastSync == null
                ? null
                : DateFormat.yMd(provider.language).add_Hm().format(lastSync),
            busy: busy(l10n.syncData),
            onTap: () => _run(
              l10n.syncData,
              l10n.connectionProblem,
              () => _sync(provider, l10n.syncComplete),
            ),
          ),
          SettingsAction(
            icon: Icons.logout,
            title: l10n.logOut,
            busy: busy(l10n.logOut),
            onTap: _logOut,
          ),
        ],
        SettingsAction(
          icon: Icons.upload,
          title: l10n.exportData,
          onTap: () => exportBackup(context),
        ),
        SettingsAction(
          icon: Icons.download,
          title: l10n.importData,
          busy: busy(l10n.importData),
          onTap: () => _run(l10n.importData, l10n.importFailed, () async {
            final imported = await provider.importData();
            _toast(
              imported ? l10n.importSuccessful : l10n.importFailed,
              failed: !imported,
            );
          }),
        ),
        if (provider.hasImportBackup)
          SettingsAction(
            icon: Icons.restore,
            title: l10n.restoreImportBackup,
            busy: busy(l10n.restoreImportBackup),
            onTap: () => _run(
              l10n.restoreImportBackup,
              l10n.restoreBackupMissing,
              () async {
                await provider.restoreLastImportBackup();
                _toast(l10n.backupRestored);
              },
            ),
          ),
        SettingsAction(
          icon: Icons.description_outlined,
          title: l10n.exportMarkdown,
          onTap: _exportReport,
        ),
        if (!user.isGuest)
          SettingsAction(
            icon: Icons.delete_forever,
            title: l10n.deleteAccount,
            destructive: true,
            busy: busy(l10n.deleteAccount),
            onTap: _deleteAccount,
          ),
      ],
    );
  }
}
