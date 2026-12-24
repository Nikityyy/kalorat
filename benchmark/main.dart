// Runs the real app and times what a user does in it, from the finger lifting
// to the result standing on the screen. See benchmark/README.md.
//
//   flutter build web --release -t benchmark/main.dart
//   flutter build apk --release -t benchmark/main.dart
//
// The first start fills the app with a year of meals and stops; the next one
// measures. Results are printed as one line starting with "BENCH ".
// ignore_for_file: depend_on_referenced_packages, avoid_print
import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive_flutter/hive_flutter.dart';
import 'package:http/http.dart' as http;
import 'package:image_picker_platform_interface/image_picker_platform_interface.dart';
import 'package:kalorat/main.dart' as app;
import 'package:kalorat/models/models.dart';
import 'package:kalorat/providers/app_provider.dart';
import 'package:kalorat/screens/add_weight_screen.dart';
import 'package:kalorat/screens/home/photo_review_view.dart';
import 'package:kalorat/screens/main_screen.dart';
import 'package:kalorat/screens/meal_detail_screen.dart';
import 'package:kalorat/screens/progress_screen.dart';
import 'package:kalorat/screens/settings/settings_screen.dart';
import 'package:kalorat/services/database_service.dart';
import 'package:kalorat/services/hints/first_use_hints.dart';
import 'package:kalorat/services/photo_store.dart';
import 'package:kalorat/widgets/floating_tab_bar.dart';
import 'package:kalorat/widgets/today/day_ridge.dart';
import 'package:kalorat/widgets/today/meal_row.dart';
import 'package:provider/provider.dart';

import 'host_stub.dart' if (dart.library.js_interop) 'host_web.dart' as host;

const _files = String.fromEnvironment('BENCH_FILES', defaultValue: 'bench');
const _rounds = int.fromEnvironment('BENCH_ROUNDS', defaultValue: 3);

Future<Uint8List> _file(String name) async {
  final base = kIsWeb ? Uri.base.resolve('$_files/') : Uri.parse('$_files/');
  final response = await http.get(base.resolve(name));
  if (response.statusCode != 200) throw StateError('No $name');
  return response.bodyBytes;
}

void main() async {
  final sinceStart = Stopwatch()..start();
  WidgetsFlutterBinding.ensureInitialized();
  final db = DatabaseService();
  await db.init();
  final settings = Hive.box('settings_box');
  if (settings.get('bench_seeded') != true) {
    await _seed(db);
    await settings.put('bench_seeded', true);
    await Hive.close();
    print('BENCH_SEEDED');
    return;
  }
  if (kIsWeb && Uri.base.query == 'look') return app.main();
  ImagePickerPlatform.instance = _GalleryOfPhotos();
  final bench = _Bench();
  bench.watchStart(sinceStart);
  app.main();
  unawaited(bench.run());
}

Future<void> _seed(DatabaseService db) async {
  final random = math.Random(7);
  final photos = [for (var i = 0; i < 6; i++) await _file('stored_$i.jpg')];
  await db.saveUser(
    UserModel(
      name: 'Bench',
      birthdate: DateTime(1995),
      height: 180,
      weight: 80,
      language: 'en',
      geminiApiKey: 'bench-key',
      onboardingCompleted: true,
      mealRemindersEnabled: false,
      weightRemindersEnabled: false,
    ),
  );
  await db.markAccurateModeDefaultMigrated();
  final now = DateTime.now();
  final meals = <MealModel>[];
  for (var day = 0; day < 365; day++) {
    for (var n = 0; n < 4; n++) {
      final at = DateTime(now.year, now.month, now.day - day, 0, 5 + n * 5);
      meals.add(
        MealModel(
          id: '${at.millisecondsSinceEpoch}',
          timestamp: at,
          photoPaths: [
            if (day < 45 && !(day == 0 && n > 1))
              await PhotoStore.instance.save(photos[(day * 4 + n) % 6]),
          ],
          mealName: 'Meal ${random.nextInt(60)}',
          calories: 300 + random.nextInt(500).toDouble(),
          protein: 20 + random.nextInt(30).toDouble(),
          carbs: 30 + random.nextInt(60).toDouble(),
          fats: 10 + random.nextInt(25).toDouble(),
        ),
      );
    }
  }
  await db.saveMealsBatch(meals);
  await db.saveWeightsBatch([
    for (var i = 0; i < 120; i++)
      WeightModel(
        date: DateTime(now.year, now.month, now.day - 1 - i * 3),
        weight: 80 + math.sin(i / 9) * 3,
      ),
  ]);
  for (final hint in FirstUseHint.values) {
    await FirstUseHints.markSeen(hint);
  }
}

/// Full size phone photos, as the gallery hands them over.
class _GalleryOfPhotos extends ImagePickerPlatform {
  static int count = 1;
  static final Map<int, Uint8List> _bytes = {};

  static Future<void> load() async {
    for (var i = 0; i < 5; i++) {
      _bytes[i] = await _file('camera_$i.jpg');
    }
  }

  @override
  Future<List<XFile>> getMultiImageWithOptions({
    MultiImagePickerOptions options = const MultiImagePickerOptions(),
  }) async => [
    for (var i = 0; i < count; i++)
      await host.pickedFile(_bytes[i]!, 'camera_$i.jpg'),
  ];

  @override
  Future<LostDataResponse> getLostData() async => LostDataResponse.empty();
}

class _Bench {
  final Map<String, List<double>> _done = {};
  final Map<String, List<double>> _worst = {};
  late final LiveWidgetController _c;
  final _clock = Stopwatch()..start();
  double _worstFrame = 0;

  void watchStart(Stopwatch sinceStart) {
    _c = LiveWidgetController(WidgetsBinding.instance);
    SchedulerBinding.instance.addTimingsCallback((timings) {
      for (final t in timings) {
        final ms = (t.buildDuration + t.rasterDuration).inMicroseconds / 1000;
        if (ms > _worstFrame) _worstFrame = ms;
      }
    });
  }

  double _now() => _clock.elapsedMicroseconds / 1000;

  bool has(FinderBase<Element> f) =>
      WidgetsBinding.instance.rootElement != null && f.evaluate().isNotEmpty;

  /// Whether a page of this type stands on the screen: its slide is over.
  bool shown<T>() {
    final found = find.byType(T).evaluate();
    if (found.isEmpty) return false;
    final animation = ModalRoute.of(found.last)?.animation;
    return animation == null || animation.isCompleted;
  }

  Future<double> until(
    bool Function() done, {
    Duration timeout = const Duration(seconds: 20),
  }) async {
    final from = _now();
    while (!done()) {
      if (_now() - from > timeout.inMilliseconds) {
        throw TimeoutException('never done');
      }
      await Future<void>.delayed(const Duration(milliseconds: 2));
    }
    // It counts once it has been painted.
    if (SchedulerBinding.instance.hasScheduledFrame) {
      await SchedulerBinding.instance.endOfFrame;
    }
    return _now();
  }

  Future<void> idle([int ms = 700]) =>
      Future<void>.delayed(Duration(milliseconds: ms));

  Future<void> tap(FinderBase<Element> f) => _c.tap(f, warnIfMissed: false);

  /// Times [action] until [done]. A failure is noted and the rest goes on.
  Future<void> time(
    String name,
    FutureOr<void> Function() action,
    bool Function() done,
  ) async {
    _worstFrame = 0;
    final from = _now();
    try {
      await action();
      final at = await until(done);
      (_done[name] ??= []).add(at - from);
      await idle(250);
      (_worst[name] ??= []).add(_worstFrame);
    } catch (e) {
      print('BENCH_FAIL $name: $e');
    }
    await idle(500);
  }

  AppProvider get provider => find
      .byType(MainScreen, skipOffstage: false)
      .evaluate()
      .first
      .read<AppProvider>();

  Future<void> tab(int i) async {
    await tap(tabIcon(i));
    await idle(900);
  }

  Finder tabIcon(int i) => find.descendant(
    of: find.byType(FloatingTabBar),
    matching: find.byIcon(FloatingTabBarIcons.icons[i]),
  );

  NavigatorState get _nav =>
      _c.state<NavigatorState>(find.byType(Navigator).first);

  void home() => _nav.popUntil((r) => r.isFirst);

  Finder label(String text) => find.text(text).hitTestable();

  Future<void> removeNewMeals(Set<String> before) async {
    for (final meal in provider.getAllMeals()) {
      if (!before.contains(meal.id)) await provider.deleteMeal(meal.id);
    }
  }

  Future<void> run() async {
    try {
      await until(() => has(find.byType(FloatingTabBar)));
      print('BENCH_START ${host.sinceNavigation() ?? _now()}');
      await _GalleryOfPhotos.load();
      await idle(3000);
      final before = {for (final m in provider.getAllMeals()) m.id};
      final parts = {
        'tabs': _tabs,
        'progress': _dayAndProgress,
        'meal': _meal,
        'settings': _weightAndSettings,
        'quicklog': _quickLog,
        'gallery': _gallery,
        'camera': _camera,
        'barcode': _barcode,
      };
      final only = Uri.base.queryParameters['only']?.split(',');
      for (var round = 0; round < _rounds; round++) {
        for (final MapEntry(key: name, value: part) in parts.entries) {
          if (only != null && !only.contains(name)) continue;
          try {
            await part(round);
          } catch (e, s) {
            print('BENCH_FAIL part: $e $s');
          }
          home();
          host.showBarcode('');
          await idle();
          if (!settledOn(1)) await tab(1);
          await removeNewMeals(before);
          await idle(300);
        }
      }
    } catch (e, s) {
      print('BENCH_FAIL run: $e $s');
    }
    double median(List<double> v) => (List.of(v)..sort())[v.length ~/ 2];
    print(
      'BENCH ${jsonEncode({
        for (final MapEntry(:key, :value) in _done.entries) key: {
            'ms': median(value).round(),
            'worstFrame': median(_worst[key]!).round(),
            'all': [for (final v in value) v.round()],
          },
      })}',
    );
  }

  bool settledOn(int page) {
    final controller = _c.widget<PageView>(find.byType(PageView).first);
    final at = controller.controller!.page!;
    return (at - page).abs() < 0.001;
  }

  Future<void> _tabs(int round) async {
    await time(
      'tab_camera_to_today',
      () => tap(tabIcon(0)),
      () => settledOn(0),
    );
    await time(
      'tab_today_to_progress',
      () => tap(tabIcon(2)),
      () => settledOn(2),
    );
    await time(
      'tab_progress_to_camera',
      () => tap(tabIcon(1)),
      () => settledOn(1),
    );
    await idle(600);
  }

  Future<void> _dayAndProgress(int round) async {
    await tab(0);
    var day = _shownDay();
    await time(
      'today_previous_day',
      () => tap(find.byIcon(Icons.chevron_left).hitTestable().first),
      () => _shownDay() != day,
    );
    day = _shownDay();
    await time(
      'today_next_day',
      () => tap(find.byIcon(Icons.chevron_right).hitTestable().first),
      () => _shownDay() != day,
    );
    await tab(2);
    for (final (name, text) in [
      ('progress_month', 'Month'),
      ('progress_year', 'Year'),
      ('progress_week', 'Week'),
    ]) {
      await time(
        name,
        () => tap(label(text).first),
        () => !SchedulerBinding.instance.hasScheduledFrame,
      );
    }
    await tab(1);
  }

  /// Scrolls the Today tab down, or back to its top.
  void _scrollToday(double? by) {
    final position = _c
        .state<ScrollableState>(
          find
              .descendant(
                of: find.byType(CustomScrollView).first,
                matching: find.byType(Scrollable),
              )
              .first,
        )
        .position;
    position.jumpTo(
      by == null ? 0 : math.min(position.pixels + by, position.maxScrollExtent),
    );
  }

  /// The day on the Today tab, by the meals in its chart.
  String _shownDay() =>
      _c.widget<DayRidge>(find.byType(DayRidge).first).steps.first.id;

  Future<void> _meal(int round) async {
    await tab(0);
    final row = find.byType(MealRow).hitTestable();
    for (var i = 0; i < 6 && !has(row); i++) {
      _scrollToday(200);
      await idle(200);
    }
    final meal = _c.widget<MealRow>(row.first).meal;
    await time('meal_open', () => tap(row.first), shown<MealDetailScreen>);
    await time(
      'meal_save_edit',
      () => tap(label('Save')),
      () => !has(find.byType(MealDetailScreen)),
    );
    await time(
      'meal_repeat',
      () => provider.repeatMeal(meal),
      () => _c
          .widgetList<MealRow>(find.byType(MealRow))
          .any((r) => r.meal.id != meal.id),
    );
    final newest = provider.getAllMeals().first;
    await time(
      'meal_delete',
      () => provider.deleteMeal(newest.id),
      () => !_c
          .widgetList<MealRow>(find.byType(MealRow))
          .any((r) => r.meal.id == newest.id),
    );
    _scrollToday(null);
    await tab(1);
  }

  Future<void> _weightAndSettings(int round) async {
    await tab(2);
    await time(
      'settings_open',
      () => tap(find.byIcon(Icons.settings).hitTestable()),
      shown<SettingsScreen>,
    );
    final useGrams = provider.user!.useGramsByDefault;
    await time(
      'settings_switch',
      () => provider.updateUser(useGramsByDefault: !useGrams),
      () => provider.user!.useGramsByDefault != useGrams,
    );
    home();
    await idle();
    for (var i = 0; i < 12 && !has(label('Log weight')); i++) {
      final position = _progressList.controller!.position;
      position.jumpTo(
        math.min(position.pixels + 200, position.maxScrollExtent),
      );
      await idle(200);
    }
    await time(
      'weight_open',
      () => tap(label('Log weight')),
      shown<AddWeightScreen>,
    );
    final field = _c.widget<TextField>(
      find.descendant(
        of: find.byType(AddWeightScreen),
        matching: find.byType(TextField),
      ),
    );
    field.controller!.text = '80.5';
    await time(
      'weight_save',
      () => tap(label('Save')),
      () => !has(find.byType(AddWeightScreen)),
    );
    await provider.deleteWeight(DateTime.now());
    _progressList.controller!.jumpTo(0);
    await tab(1);
  }

  ListView get _progressList => _c.widget<ListView>(
    find
        .descendant(
          of: find.byType(ProgressScreen),
          matching: find.byType(ListView),
        )
        .first,
  );

  Finder get _quickLogButton => find.byIcon(Icons.edit_note).hitTestable();

  bool sheetShown() {
    final found = find.byType(BottomSheet).evaluate();
    return found.isNotEmpty &&
        (ModalRoute.of(found.last)?.animation?.isCompleted ?? false);
  }

  Future<void> _quickLog(int round) async {
    await time('quicklog_open', () => tap(_quickLogButton), sheetShown);
    final field = _c.widget<TextField>(
      find.descendant(
        of: find.byType(BottomSheet),
        matching: find.byType(TextField),
      ),
    );
    field.controller!.text = 'product $round';
    await idle(200);
    await time(
      'product_search',
      () => tap(label('Search Open Food Facts')),
      () => has(find.textContaining('Found product')),
    );
    await time(
      'product_open',
      () => tap(find.textContaining('Found product').hitTestable().first),
      shown<MealDetailScreen>,
    );
    await time(
      'meal_log',
      () => tap(label('Log meal')),
      () => !has(find.byType(MealDetailScreen)),
    );
  }

  /// The photos stand in the review, each with its picture.
  bool photosShown(int count) {
    final review = find.byType(PhotoReviewView);
    if (!has(review)) return false;
    final images = find.descendant(of: review, matching: find.byType(RawImage));
    return _c
            .widgetList<RawImage>(images)
            .where((i) => i.image != null)
            .length >=
        count;
  }

  Future<void> _discardPhotos() async {
    await tap(label('Discard').first);
    await idle();
    await tap(label('Discard').last);
    await until(() => !has(find.byType(PhotoReviewView)));
    await idle();
  }

  Future<void> _gallery(int round) async {
    final button = find.byIcon(Icons.photo_library).hitTestable();
    for (final (name, count, done) in [
      ('gallery_opens', 1, () => has(find.byType(PhotoReviewView))),
      ('gallery_1_photo', 1, () => photosShown(1)),
      ('gallery_5_first', 5, () => photosShown(1)),
      ('gallery_5_photo', 5, () => photosShown(5)),
    ]) {
      _GalleryOfPhotos.count = count;
      await time(name, () => tap(button), done);
      await until(() => photosShown(count));
      await _discardPhotos();
    }
  }

  Future<void> _camera(int round) async {
    final shutter = find.byKey(const ValueKey('bench-shutter'));
    final button = has(shutter)
        ? shutter
        : find.byWidgetPredicate(
            (w) => w.runtimeType.toString() == 'ShutterButton',
          );
    await time('shutter', () async {
      if (has(button)) {
        await tap(button);
      } else {
        // The shutter is the middle of the bottom bar.
        final gallery = _c.getCenter(find.byIcon(Icons.photo_library));
        final note = _c.getCenter(find.byIcon(Icons.edit_note));
        await _c.tapAt(Offset((gallery.dx + note.dx) / 2, gallery.dy));
      }
    }, () => photosShown(1));
    await tap(label('Analyze').first);
    await until(sheetShown);
    await idle(300);
    await time(
      'analysis_app_overhead',
      () => tap(label('Analyze').last),
      shown<MealDetailScreen>,
    );
    await time(
      'analysis_log',
      () => tap(label('Log meal')),
      () => !has(find.byType(MealDetailScreen)),
    );
  }

  Future<void> _barcode(int round) async {
    if (!host.canShowBarcode) return;
    await idle(1500);
    final code = _ean('40000000${1000 + round}');
    for (final name in ['barcode_new_product', 'barcode_known_product']) {
      await time(name, () => host.showBarcode(code), shown<MealDetailScreen>);
      host.showBarcode('');
      home();
      await idle(4500);
    }
  }

  static String _ean(String twelve) {
    var sum = 0;
    for (var i = 0; i < 12; i++) {
      sum += int.parse(twelve[i]) * (i.isEven ? 1 : 3);
    }
    return '$twelve${(10 - sum % 10) % 10}';
  }
}

abstract final class FloatingTabBarIcons {
  static const icons = [Icons.landscape, Icons.photo_camera, Icons.bar_chart];
}
