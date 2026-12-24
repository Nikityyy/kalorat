import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';

import '../../extensions/l10n_extension.dart';
import '../../models/models.dart';
import '../../providers/app_provider.dart';
import '../../theme/app_colors.dart';
import '../../theme/app_typography.dart';
import '../../widgets/common/adaptive.dart';
import 'settings_widgets.dart';

/// Who the user is and what they want, and the calorie target it makes.
class ProfileSection extends StatelessWidget {
  final UserModel user;

  const ProfileSection({super.key, required this.user});

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final provider = context.read<AppProvider>();
    final locale = Localizations.localeOf(context).toString();

    /// Saves a typed measure, unless it is not one a person can have.
    bool saveNumber(
      String text,
      double low,
      double high,
      void Function(double) save,
    ) {
      final value = PromptField.parseNumber(text);
      if (value == null || value < low || value > high) return false;
      save(value);
      return true;
    }

    return SettingsSection(
      title: l10n.profile,
      rows: [
        SettingsField(
          label: l10n.name,
          value: user.name,
          autofillHints: const [AutofillHints.givenName],
          onSave: (text) {
            provider.updateUser(name: text);
            return true;
          },
        ),
        Row(
          children: [
            Expanded(
              child: SettingsField(
                label: l10n.heightCm,
                value: PromptField.numberText(context, user.height),
                keyboardType: PromptField.number,
                onSave: (text) => saveNumber(
                  text,
                  80,
                  260,
                  (v) => provider.updateUser(height: v),
                ),
              ),
            ),
            Expanded(
              child: SettingsField(
                label: l10n.weightKg,
                value: PromptField.numberText(context, user.weight),
                keyboardType: PromptField.number,
                onSave: (text) => saveNumber(
                  text,
                  20,
                  400,
                  (v) => provider.updateUser(weight: v),
                ),
              ),
            ),
          ],
        ),
        ListTile(
          title: Text(l10n.birthdate, style: AppTypography.body),
          subtitle: Text(l10n.ageYears(user.age), style: AppTypography.meta),
          trailing: Text(
            DateFormat.yMMMd(locale).format(user.birthdate),
            style: AppTypography.secondary,
          ),
          onTap: () async {
            final picked = await pickDate(
              context,
              initial: user.birthdate,
              first: DateTime(1900),
              last: DateTime.now(),
            );
            if (picked != null) provider.updateUser(birthdate: picked);
          },
        ),
        SettingsPicker(
          title: l10n.genderLabel,
          options: {0: l10n.male, 1: l10n.female},
          value: user.genderIndex,
          onChanged: (v) => provider.updateUser(gender: v),
        ),
        SettingsPicker(
          title: l10n.goalLabel,
          options: {
            0: l10n.loseWeight,
            1: l10n.maintainWeight,
            2: l10n.gainMuscle,
          },
          value: user.goalIndex,
          onChanged: (v) => provider.updateUser(goal: v),
        ),
        SettingsPicker(
          title: l10n.activityLevel,
          options: {
            0: l10n.sedentary,
            1: l10n.lightlyActive,
            2: l10n.moderatelyActive,
            3: l10n.activeLevel,
            4: l10n.veryActive,
          },
          value: user.activityLevelIndex,
          onChanged: (v) => provider.updateUser(activityLevel: v),
        ),
        ListTile(
          title: Text(l10n.dailyCalorieTarget, style: AppTypography.body),
          trailing: Text(
            '${NumberFormat.decimalPattern(locale).format(user.dailyCalorieTarget.round())} kcal',
            style: AppTypography.number(
              weight: FontWeight.w700,
              color: AppColors.primary,
            ),
          ),
        ),
      ],
    );
  }
}
