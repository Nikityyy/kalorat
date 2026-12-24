import 'package:flutter_test/flutter_test.dart';
import 'package:kalorat/models/models.dart';

void main() {
  final now = DateTime.now();

  UserModel user({
    DateTime? birthdate,
    double height = 180,
    double weight = 80,
    int gender = 0,
    int goal = 1,
    int activityLevel = 0,
  }) => UserModel(
    name: 'Test',
    birthdate: birthdate ?? DateTime(now.year - 30, now.month, now.day),
    height: height,
    weight: weight,
    gender: gender,
    goal: goal,
    activityLevel: activityLevel,
  );

  test('a year is added on the birthday, not before', () {
    expect(user().age, 30);
    expect(
      user(birthdate: DateTime(now.year - 30, now.month, now.day + 1)).age,
      29,
    );
  });

  test('the BMI falls into its category', () {
    expect(user(weight: 75).bmi, closeTo(23.15, 0.01));
    expect(user(weight: 55).bmiCategory, 'underweight');
    expect(user(weight: 75).bmiCategory, 'normal');
    expect(user(weight: 90).bmiCategory, 'overweight');
    expect(user(weight: 106).bmiCategory, 'obese');
  });

  test('the calorie target follows Mifflin-St Jeor and the goal', () {
    // 10 × 80 kg + 6.25 × 180 cm − 5 × 30 years = 1775, +5 or −161, × 1.2.
    expect(user().dailyCalorieTarget, closeTo(2136, 0.01));
    expect(user(gender: 1).dailyCalorieTarget, closeTo(1936.8, 0.01));
    expect(user(goal: 0).dailyCalorieTarget, closeTo(2136 - 500, 0.01));
    expect(user(goal: 2).dailyCalorieTarget, closeTo(2136 + 100, 0.01));
    expect(
      user(activityLevel: 2).dailyCalorieTarget,
      greaterThan(user().dailyCalorieTarget),
    );
  });

  test('protein, carbs and fat add up to the calorie target', () {
    for (final goal in [0, 1, 2]) {
      final u = user(goal: goal);
      expect(
        u.dailyProteinTarget * 4 + u.dailyCarbTarget * 4 + u.dailyFatTarget * 9,
        closeTo(u.dailyCalorieTarget, 0.01),
      );
    }
    expect(user(goal: 0).dailyProteinTarget, closeTo(80 * 1.8, 0.01));
  });

  group('a profile', () {
    final full = UserModel(
      name: 'Test',
      birthdate: DateTime(1990, 5, 15),
      height: 175.5,
      weight: 72.3,
      language: 'en',
      onboardingCompleted: true,
      mealRemindersEnabled: false,
      goal: 2,
      gender: 1,
      healthSyncEnabled: true,
      isGuest: false,
      supabaseUserId: 'id',
      email: 'someone@example.com',
      photoUrl: 'https://example.com/me.jpg',
      activityLevel: 3,
      dayStartHour: 4,
      useAccurateMode: false,
    );

    test('survives a backup', () {
      expect(UserModel.fromJson(full.toJson()).toJson(), full.toJson());
    });

    test('from an old backup gets defaults for what it lacks', () {
      final old = UserModel.fromJson({
        'birthdate': '1990-01-01T00:00:00.000',
        'height': 180,
        'weight': 80,
      });
      expect(old.height, 180.0);
      expect(old.isGuest, isTrue);
      expect(old.useAccurateMode, isTrue);
    });

    test('keeps nothing of the account after signing out', () {
      final guest = full.withoutAccount();
      expect(guest.isGuest, isTrue);
      expect(guest.email, isNull);
      expect(guest.supabaseUserId, isNull);
      expect(guest.photoUrl, isNull);
      expect(guest.dayStartHour, 4);
    });
  });
}
