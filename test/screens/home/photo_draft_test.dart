import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:hive/hive.dart';
import 'package:kalorat/screens/home/photo_draft.dart';
import 'package:kalorat/services/photo_store.dart';

void main() {
  late Directory directory;
  late List<int> unreadable;
  late PhotoDraft draft;

  final picture = Uint8List.fromList([1, 2, 3]);

  /// What a restarted app brings back.
  Future<PhotoDraft> restarted() async {
    await draft.persisted;
    final next = PhotoDraft();
    await next.restore();
    return next;
  }

  /// Storing goes through the disk, which takes as long as it takes.
  Future<void> until(FutureOr<bool> Function() done) async {
    final clock = Stopwatch()..start();
    while (!await done() && clock.elapsed < const Duration(seconds: 10)) {
      await Future<void>.delayed(const Duration(milliseconds: 5));
    }
  }

  setUp(() async {
    directory = await Directory.systemTemp.createTemp('kalorat_draft_test_');
    Hive.init(directory.path);
    await Hive.openBox<dynamic>('settings_box');
    PhotoStore.instance = await PhotoStore.open();
    unreadable = [];
    draft = PhotoDraft(onUnreadable: unreadable.add);
  });

  tearDown(() async {
    await draft.persisted;
    PhotoStore.instance = PhotoStore(null);
    await Hive.close();
    await directory.delete(recursive: true);
  });

  test('a photo is there at once and kept once its bytes are', () async {
    final bytes = Completer<Uint8List>();
    final [photo] = draft.addAll([bytes.future]);
    expect(draft.photos, [photo]);
    expect((await restarted()).photos, isEmpty, reason: 'nothing to show yet');

    bytes.complete(picture);
    await until(() async => (await restarted()).photos.isNotEmpty);
    expect((await restarted()).photos, [photo]);
  });

  test('an unreadable photo leaves, the others stay', () async {
    draft.addAll([
      Future.value(picture),
      Future.error(const FormatException('HEIC')),
    ]);
    expect(draft.photos, hasLength(2));
    await until(() => unreadable.isNotEmpty);
    expect(draft.photos, hasLength(1));
    expect(unreadable, [1]);
  });

  test('a photo removed while it arrives causes no message', () async {
    final bytes = Completer<Uint8List>();
    final [photo] = draft.addAll([bytes.future]);
    draft.remove(photo);
    bytes.completeError(const FormatException('HEIC'));
    await pumpEventQueue();
    expect(unreadable, isEmpty);
    expect(draft.isEmpty, isTrue);
  });

  test('the cover photo says when the meal was', () async {
    final taken = DateTime(2026, 5, 1, 12, 30);
    final [first, second] = draft.addAll([
      Future.value(picture),
      Future.value(picture),
    ]);
    draft.setTakenAt(second, taken);
    expect(draft.takenAt, isNull);
    draft.move(1, 0);
    expect(draft.photos, [second, first]);
    expect(draft.mealTime, taken);
    await until(() async => (await restarted()).photos.length == 2);
    expect((await restarted()).mealTime, taken);

    draft.setUsePhotoTime(false);
    expect(DateTime.now().difference(draft.mealTime).inMinutes, 0);
  });

  test('starting over forgets everything but the logged photos', () async {
    final [photo] = draft.addAll([Future.value(picture)]);
    await pumpEventQueue();
    draft
      ..note = 'half of it'
      ..setHasLeftovers(true);
    expect(draft.canAnalyze, isFalse, reason: 'no photo of the leftovers');

    draft.clear();
    expect(draft.note, isNull);
    expect(draft.canAnalyze, isTrue);
    expect((await restarted()).isEmpty, isTrue);
    expect(await PhotoStore.instance.read(photo), picture);
  });
}
