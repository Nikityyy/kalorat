import 'package:kalorat/models/meal_model.dart';

/// Things many tests need.
abstract final class TestData {
  static MealModel sampleMeal({
    String? id,
    DateTime? timestamp,
    List<String>? photoPaths,
  }) => MealModel(
    id: id ?? DateTime.now().millisecondsSinceEpoch.toString(),
    timestamp: timestamp ?? DateTime.now(),
    photoPaths: photoPaths ?? ['/test/photo.jpg'],
    mealName: 'Test Meal',
    calories: 500,
    protein: 25,
    carbs: 50,
    fats: 15,
  );
}
