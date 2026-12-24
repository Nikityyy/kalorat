import 'package:flutter/material.dart';

import '../../extensions/l10n_extension.dart';
import '../../theme/app_colors.dart';
import '../../theme/app_typography.dart';
import '../../utils/haptics.dart';
import '../../widgets/common/adaptive.dart';
import '../../widgets/common/app_card.dart';

/// A titled card with rows, a line between each two.
class SettingsSection extends StatelessWidget {
  final String title;
  final List<Widget> rows;

  const SettingsSection({super.key, required this.title, required this.rows});

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 24),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.only(left: 4, bottom: 8),
            child: Text(
              title,
              style: AppTypography.secondary.copyWith(
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
          AppCard(
            backgroundColor: AppColors.surface,
            padding: EdgeInsets.zero,
            // The rows' touch ripples need a Material above the card's colour.
            child: Material(
              type: MaterialType.transparency,
              child: Column(
                children: [
                  for (final (i, row) in rows.indexed) ...[
                    if (i > 0)
                      const Divider(height: 1, indent: 16, endIndent: 16),
                    row,
                  ],
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// A row that does something or opens something when tapped.
class SettingsAction extends StatelessWidget {
  final IconData icon;
  final String title;
  final String? subtitle;
  final VoidCallback? onTap;
  final bool destructive;

  /// Shows a spinner in place of the icon.
  final bool busy;

  /// Shows that the row leads to another page.
  final bool opensPage;

  const SettingsAction({
    super.key,
    required this.icon,
    required this.title,
    this.subtitle,
    this.onTap,
    this.destructive = false,
    this.busy = false,
    this.opensPage = false,
  });

  @override
  Widget build(BuildContext context) {
    final color = destructive ? AppColors.negative : null;
    return ListTile(
      leading: busy
          ? SizedBox.square(
              dimension: 24,
              child: CircularProgressIndicator(
                strokeWidth: 2,
                color: AppColors.primary,
              ),
            )
          : Icon(icon, color: color ?? AppColors.primary),
      title: Text(title, style: AppTypography.body.copyWith(color: color)),
      subtitle: subtitle == null
          ? null
          : Text(subtitle!, style: AppTypography.meta),
      trailing: opensPage
          ? Icon(Icons.chevron_right, size: 20, color: AppColors.ink3)
          : null,
      onTap: busy ? null : onTap,
    );
  }
}

class SettingsSwitch extends StatelessWidget {
  final String title;
  final String? subtitle;
  final bool value;
  final ValueChanged<bool> onChanged;

  const SettingsSwitch({
    super.key,
    required this.title,
    this.subtitle,
    required this.value,
    required this.onChanged,
  });

  @override
  Widget build(BuildContext context) {
    return SwitchListTile(
      title: Text(title, style: AppTypography.body),
      subtitle: subtitle == null
          ? null
          : Text(subtitle!, style: AppTypography.meta),
      value: value,
      activeThumbColor: AppColors.primary,
      onChanged: (v) {
        Haptics.selection();
        onChanged(v);
      },
    );
  }
}

/// A row with its value at the end; a tap opens the other options.
class SettingsPicker<T> extends StatelessWidget {
  final String title;
  final String? subtitle;
  final Map<T, String> options;
  final T? value;
  final ValueChanged<T> onChanged;

  const SettingsPicker({
    super.key,
    required this.title,
    this.subtitle,
    required this.options,
    required this.value,
    required this.onChanged,
  });

  @override
  Widget build(BuildContext context) {
    return MenuAnchor(
      alignmentOffset: const Offset(16, 0),
      style: MenuStyle(
        backgroundColor: WidgetStatePropertyAll(AppColors.canvas),
      ),
      menuChildren: [
        for (final MapEntry(key: option, value: label) in options.entries)
          MenuItemButton(
            trailingIcon: Icon(
              Icons.check,
              size: 20,
              color: option == value ? AppColors.primary : Colors.transparent,
            ),
            onPressed: () {
              Haptics.selection();
              onChanged(option);
            },
            child: Text(label, style: AppTypography.body),
          ),
      ],
      builder: (context, menu, _) => ListTile(
        title: Text(title, style: AppTypography.body),
        subtitle: subtitle == null
            ? null
            : Text(subtitle!, style: AppTypography.meta),
        trailing: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              options[value] ?? context.l10n.notSet,
              style: AppTypography.secondary,
            ),
            const SizedBox(width: 4),
            Icon(Icons.unfold_more, size: 18, color: AppColors.ink3),
          ],
        ),
        onTap: () => menu.isOpen ? menu.close() : menu.open(),
      ),
    );
  }
}

/// A text the user types, saved as soon as they leave the field.
class SettingsField extends StatefulWidget {
  final String label;
  final String value;
  final String? suffix;
  final TextInputType? keyboardType;
  final Iterable<String>? autofillHints;

  /// A secret: hidden until the eye is tapped.
  final bool secret;

  /// Saves the new text. False when it cannot be used: the field goes back
  /// to its old text.
  final bool Function(String text) onSave;

  const SettingsField({
    super.key,
    required this.label,
    required this.value,
    required this.onSave,
    this.suffix,
    this.keyboardType,
    this.autofillHints,
    this.secret = false,
  });

  @override
  State<SettingsField> createState() => _SettingsFieldState();
}

class _SettingsFieldState extends State<SettingsField> {
  late final _controller = TextEditingController(text: widget.value);
  late String _saved = widget.value;
  late bool _hidden = widget.secret;
  final _focus = FocusNode();

  @override
  void initState() {
    super.initState();
    _focus.addListener(() {
      if (!_focus.hasFocus && !_save()) _controller.text = _saved;
    });
  }

  @override
  void didUpdateWidget(SettingsField old) {
    super.didUpdateWidget(old);
    // Changed elsewhere, for example by a sync.
    if (widget.value != old.value && !_focus.hasFocus) {
      _controller.text = _saved = widget.value;
    }
  }

  @override
  void dispose() {
    _save();
    _focus.dispose();
    _controller.dispose();
    super.dispose();
  }

  bool _save() {
    final text = _controller.text.trim();
    if (text == _saved) return true;
    if (!widget.onSave(text)) return false;
    _saved = text;
    return true;
  }

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
      child: TextField(
        controller: _controller,
        focusNode: _focus,
        magnifierConfiguration: fieldMagnifier,
        autofillHints: widget.autofillHints,
        keyboardType: widget.keyboardType,
        textInputAction: TextInputAction.done,
        obscureText: _hidden,
        autocorrect: !widget.secret,
        enableSuggestions: !widget.secret,
        style: AppTypography.body,
        onTapOutside: (_) => _focus.unfocus(),
        decoration: InputDecoration(
          labelText: widget.label,
          labelStyle: TextStyle(color: AppColors.ink2),
          suffixText: widget.suffix,
          filled: false,
          border: InputBorder.none,
          enabledBorder: InputBorder.none,
          focusedBorder: InputBorder.none,
          contentPadding: const EdgeInsets.symmetric(vertical: 8),
          suffixIcon: widget.secret
              ? IconButton(
                  icon: Icon(
                    _hidden ? Icons.visibility : Icons.visibility_off,
                    color: AppColors.ink3,
                  ),
                  onPressed: () => setState(() => _hidden = !_hidden),
                )
              : null,
        ),
      ),
    );
  }
}
