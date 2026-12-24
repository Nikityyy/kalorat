import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:hive/hive.dart';
import 'package:kalorat/models/models.dart';
import 'package:kalorat/services/database_service.dart';
import 'package:kalorat/services/photo_store.dart';

import '../helpers/test_data.dart';

void main() {
  late Directory directory;
  late DatabaseService database;
  late Box<MealModel> mealsBox;
  late PhotoStore photos;

  // Distinct, base64-inline photos like older web versions stored them.
  // Older web versions stored photos inline; real JPEG base64 starts with
  // `/9j/`, which looks like an absolute path.
  String inlinePhoto(int seed) => base64Encode(
    Uint8List.fromList([
      0xFF,
      0xD8,
      0xFF,
      ...List.generate(400, (i) => (i + seed) % 256),
    ]),
  );

  setUp(() async {
    directory = await Directory.systemTemp.createTemp('kalorat_photo_test_');
    Hive.init(directory.path);
    if (!Hive.isAdapterRegistered(0)) Hive.registerAdapter(UserModelAdapter());
    if (!Hive.isAdapterRegistered(1)) Hive.registerAdapter(MealModelAdapter());
    if (!Hive.isAdapterRegistered(2)) {
      Hive.registerAdapter(WeightModelAdapter());
    }
    await Hive.openBox<dynamic>('settings_box');
    mealsBox = await Hive.openBox<MealModel>('test_meals');
    photos = await PhotoStore.open();
    database = DatabaseService();
    await database.initForTest(
      userBox: await Hive.openBox<UserModel>(DatabaseService.userBoxName),
      mealsBox: mealsBox,
      weightsBox: await Hive.openBox<WeightModel>('test_weights'),
      photoStore: photos,
    );
  });

  tearDown(() async {
    PhotoStore.instance = PhotoStore(null);
    await Hive.close();
    await directory.delete(recursive: true);
  });

  test('migrates inline photos of existing meals into the store', () async {
    final updatedAt = DateTime.utc(2026, 1, 2, 3, 4, 5);
    final photo = inlinePhoto(1);
    final meal = TestData.sampleMeal(
      id: 'm1',
      photoPaths: [photo, '/native/file.jpg'],
    ).copyWith(updatedAt: updatedAt);
    await mealsBox.put(meal.id, meal);
    await mealsBox.put('m2', TestData.sampleMeal(id: 'm2', photoPaths: []));

    expect(await database.migrateInlinePhotos(), isTrue);

    final migrated = database.getMealById('m1')!;
    expect(PhotoStore.isRef(migrated.photoPaths.first), isTrue);
    expect(migrated.photoPaths.last, '/native/file.jpg');
    expect(await photos.read(migrated.photoPaths.first), base64Decode(photo));
    expect(migrated.updatedAt, updatedAt, reason: 'must not look like an edit');
    expect(
      database
          .getMealsByDate(migrated.timestamp)
          .firstWhere((m) => m.id == 'm1')
          .photoPaths,
      migrated.photoPaths,
      reason: 'indices see the migrated meal',
    );

    expect(await database.migrateInlinePhotos(), isFalse, reason: 'idempotent');
  });

  test(
    'a photo just saved reads back without the box, until deleted',
    () async {
      final bytes = Uint8List.fromList([0xFF, 0xD8, 1, 2, 3]);
      final ref = await photos.save(bytes);
      expect(await photos.read(ref), bytes);
      // Another store on the same box reads it from IndexedDB.
      final other = PhotoStore(Hive.lazyBox<Uint8List>(PhotoStore.boxName));
      expect(await other.read(ref), bytes);
      await photos.delete(ref);
      expect(await photos.read(ref), isNull);
    },
  );

  test('only the last few saved photos are kept in memory', () async {
    final refs = [
      for (var i = 0; i < 8; i++) await photos.save(Uint8List.fromList([i])),
    ];
    // Gone from the box behind the store's back: only memory still has it.
    final box = Hive.lazyBox<Uint8List>(PhotoStore.boxName);
    await box.deleteAll([for (final r in refs) r.substring('kphoto:'.length)]);
    expect(await photos.read(refs.first), isNull);
    expect(await photos.read(refs.last), Uint8List.fromList([7]));
  });

  test('recognizes JPEG base64 as inline, not as a file path', () {
    expect(inlinePhoto(0), startsWith('/9j/'));
    expect(PhotoStore.isInlineBase64(inlinePhoto(0)), isTrue);
    expect(PhotoStore.isInlineBase64('/data/user/0/app/meal_1.jpg'), isFalse);
    expect(
      PhotoStore.isInlineBase64('blob:http://localhost/${'a' * 300}'),
      isFalse,
    );
    expect(PhotoStore.isInlineBase64('kphoto:${'1' * 300}'), isFalse);
  });

  test('legacy inline photos stay readable before migration', () async {
    final photo = inlinePhoto(2);
    expect(await photos.read(photo), base64Decode(photo));
  });

  test('deleting a meal deletes its stored photos', () async {
    final ref = await photos.save(Uint8List.fromList([1, 2, 3]));
    await database.saveMeal(TestData.sampleMeal(id: 'm1', photoPaths: [ref]));

    await database.deleteMeal('m1');
    await database.photoCleanup;

    expect(await photos.read(ref), isNull);
  });

  test('deleting a meal keeps photos still used elsewhere', () async {
    final shared = await photos.save(Uint8List.fromList([1]));
    final pendingCapture = await photos.save(Uint8List.fromList([2]));
    await database.saveMeal(
      TestData.sampleMeal(id: 'm1', photoPaths: [shared, pendingCapture]),
    );
    await database.saveMeal(
      TestData.sampleMeal(id: 'm2', photoPaths: [shared]),
    );
    final pending = await Hive.openBox<dynamic>(
      DatabaseService.pendingPhotosBoxName,
    );
    await pending.put(DatabaseService.pendingPhotosKey, [pendingCapture]);

    await database.deleteMeal('m1');
    await database.photoCleanup;

    expect(await photos.read(shared), [1], reason: 'meal m2 still shows it');
    expect(await photos.read(pendingCapture), [2], reason: 'still in review');
  });

  test('import stores inline photos and export inlines them again', () async {
    final photo = inlinePhoto(3);
    await database.importAll({
      'version': '1.0',
      'meals': [
        TestData.sampleMeal(id: 'm1', photoPaths: [photo]).toJson(),
      ],
    });

    final stored = database.getMealById('m1')!.photoPaths.single;
    expect(PhotoStore.isRef(stored), isTrue);
    expect(jsonEncode(database.exportAll()), isNot(contains(photo)));

    final exported = await database.exportAllWithPhotos();
    expect((exported['meals'] as List).single['photoPaths'], [photo]);
  });

  test(
    'photos kept by the import backup survive deletes and restore',
    () async {
      final ref = await photos.save(Uint8List.fromList([4, 5, 6]));
      await database.saveMeal(
        TestData.sampleMeal(id: 'old', photoPaths: [ref]),
      );
      await database.importAll({'version': '1.0', 'meals': []});

      expect(await database.deleteOrphanPhotos(), 0);
      await database.restoreLastImportBackup();

      final restored = database.getMealById('old')!;
      expect(await photos.read(restored.photoPaths.single), [4, 5, 6]);
    },
  );

  test('migrates inline photos inside the import backup', () async {
    final photo = inlinePhoto(4);
    await database.saveMeal(
      TestData.sampleMeal(id: 'old', photoPaths: [photo]),
    );
    await database.importAll({'version': '1.0', 'meals': []});
    expect(jsonEncode(database.getLastImportBackup()), contains(photo));

    await database.migrateInlinePhotos();

    final backup = jsonEncode(database.getLastImportBackup());
    expect(backup, isNot(contains(photo)));
    await database.restoreLastImportBackup();
    final restored = database.getMealById('old')!.photoPaths.single;
    expect(await photos.read(restored), base64Decode(photo));
  });

  test('orphan cleanup keeps referenced and recent photos', () async {
    final box = await Hive.openLazyBox<Uint8List>(PhotoStore.boxName);
    final old = DateTime.now()
        .subtract(PhotoStore.orphanMinAge * 2)
        .millisecondsSinceEpoch;
    await box.put('$old-orphan', Uint8List.fromList([1]));
    await box.put('$old-used', Uint8List.fromList([2]));
    await box.put('$old-pending', Uint8List.fromList([3]));
    final recent = await photos.save(Uint8List.fromList([4]));
    await database.saveMeal(
      TestData.sampleMeal(id: 'm1', photoPaths: ['kphoto:$old-used']),
    );
    final pending = await Hive.openBox<dynamic>(
      DatabaseService.pendingPhotosBoxName,
    );
    await pending.put(DatabaseService.pendingPhotosKey, [
      'kphoto:$old-pending',
    ]);

    expect(await database.deleteOrphanPhotos(), 1);

    expect(await photos.read('kphoto:$old-orphan'), isNull);
    expect(await photos.read('kphoto:$old-used'), [2]);
    expect(await photos.read('kphoto:$old-pending'), [3]);
    expect(await photos.read(recent), [4]);
  });

  test('reading a stored photo warms the in-memory cache', () async {
    final bytes = Uint8List.fromList([0xFF, 0xD8, 9, 8, 7]);
    final ref = await photos.save(bytes);
    final reopened = PhotoStore(Hive.lazyBox<Uint8List>(PhotoStore.boxName));

    expect(await reopened.read(ref), bytes);
    await Hive.lazyBox<Uint8List>(
      PhotoStore.boxName,
    ).delete(ref.substring('kphoto:'.length));
    expect(await reopened.read(ref), bytes);
  });

  test('a photo has a place before its bytes are ready', () async {
    final bytes = Completer<Uint8List>();
    final (:ref, :stored) = photos.saveLater(bytes.future);
    final reading = photos.read(ref);

    bytes.complete(Uint8List.fromList([1, 2]));
    await stored;

    expect(await reading, [1, 2]);
    final reopened = PhotoStore(Hive.lazyBox<Uint8List>(PhotoStore.boxName));
    expect(await reopened.read(ref), [1, 2]);
  });

  test(
    'a photo that never arrives or is deleted first leaves nothing',
    () async {
      final failed = photos.saveLater(Future.error(StateError('unreadable')));
      await expectLater(failed.stored, throwsStateError);
      expect(await photos.read(failed.ref), isNull);

      final bytes = Completer<Uint8List>();
      final deleted = photos.saveLater(bytes.future);
      await photos.delete(deleted.ref);
      bytes.complete(Uint8List.fromList([1]));
      await deleted.stored;
      expect(await photos.read(deleted.ref), isNull);
      expect(Hive.lazyBox<Uint8List>(PhotoStore.boxName).keys, isEmpty);
    },
  );

  group('on a phone', () {
    late PhotoStore files;

    setUp(() {
      files = PhotoStore(
        Hive.lazyBox<Uint8List>(PhotoStore.boxName),
        directory: directory.path,
      );
      PhotoStore.instance = files;
    });

    List<String> photoFiles() => [
      for (final file in directory.listSync())
        if (file.path.endsWith('.jpg')) file.path,
    ];

    test('photos survive the app folder moving, as iPhones do', () async {
      final path = await files.save(Uint8List.fromList([1, 2]));
      final name = path.split('/').last;
      final reopened = PhotoStore(null, directory: directory.path);
      expect(await reopened.read('/old/install/Documents/$name'), [1, 2]);
    });

    test('a deleted meal takes its photo files along', () async {
      final shared = await files.save(Uint8List.fromList([1]));
      final own = await files.save(Uint8List.fromList([2]));
      final foreign = File('${directory.path}/holiday.jpg')
        ..writeAsBytesSync([3]);
      await database.saveMeal(
        TestData.sampleMeal(id: 'm1', photoPaths: [shared, own, foreign.path]),
      );
      await database.saveMeal(
        TestData.sampleMeal(
          id: 'm2',
          photoPaths: ['/old/install/${shared.split('/').last}'],
        ),
      );

      await database.deleteMeal('m1');
      await database.photoCleanup;

      expect(await files.read(shared), [1], reason: 'meal m2 still shows it');
      expect(File(own).existsSync(), isFalse);
      expect(foreign.existsSync(), isTrue, reason: 'not written by the store');
    });

    test('old photo files nothing uses are cleaned up', () async {
      final old = DateTime.now()
          .subtract(PhotoStore.orphanMinAge * 2)
          .millisecondsSinceEpoch;
      for (final name in ['meal_$old.jpg', 'meal_$old-used.jpg']) {
        File('${directory.path}/$name').writeAsBytesSync([1]);
      }
      final recent = await files.save(Uint8List.fromList([2]));
      await database.saveMeal(
        TestData.sampleMeal(
          id: 'm1',
          photoPaths: ['${directory.path}/meal_$old-used.jpg'],
        ),
      );

      expect(await database.deleteOrphanPhotos(), 1);

      expect(photoFiles(), hasLength(2));
      expect(await files.read(recent), [2]);
    });

    test('a backup holds the photos, not their paths', () async {
      final path = await files.save(Uint8List.fromList([1, 2, 3]));
      await database.saveMeal(
        TestData.sampleMeal(id: 'm1', photoPaths: [path]),
      );
      final exported = await database.exportAllWithPhotos();
      expect((exported['meals'] as List).single['photoPaths'], [
        base64Encode([1, 2, 3]),
      ]);
    });
  });
}
