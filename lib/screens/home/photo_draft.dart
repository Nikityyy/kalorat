import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:hive/hive.dart';

import '../../services/database_service.dart';
import '../../services/photo_store.dart';
import '../../services/photo_time_setting.dart';
import '../../widgets/leftovers_section.dart';

/// The photos of the meal about to be logged, and what was said about them.
///
/// A photo joins as soon as it is taken or picked, while its bytes are still
/// being read, shrunk and stored. The list is kept on the device, so it
/// survives a reload or restart.
class PhotoDraft extends ChangeNotifier {
  static const maxPhotos = 5;

  static const _boxName = DatabaseService.pendingPhotosBoxName;
  static const _photosKey = DatabaseService.pendingPhotosKey;
  static const _timesKey = 'pending_photo_times';

  /// Called with the photos that turned out to be unreadable.
  final ValueChanged<int>? onUnreadable;

  PhotoDraft({this.onUnreadable});

  final List<String> _photos = [];
  final Set<String> _arriving = {};
  bool _disposed = false;

  /// When each gallery photo was taken. Camera photos are taken now and have
  /// no entry.
  final Map<String, DateTime> _takenAt = {};

  List<String> get photos => List.unmodifiable(_photos);
  bool get isEmpty => _photos.isEmpty;
  bool get isNotEmpty => _photos.isNotEmpty;
  bool contains(String photo) => _photos.contains(photo);

  /// What the user wrote about the meal.
  String? note;

  // "Finished it all?" answered with no: photos of what was left on the plate
  // follow, for the next analysis only.
  bool _hasLeftovers = false;
  final List<LeftoverPhoto> _leftovers = [];
  bool get hasLeftovers => _hasLeftovers;
  List<LeftoverPhoto> get leftovers => List.unmodifiable(_leftovers);

  /// False while the leftovers still have no photo to subtract.
  bool get canAnalyze => !_hasLeftovers || _leftovers.isNotEmpty;

  bool _usePhotoTime = PhotoTimeSetting.enabled;
  bool get usePhotoTime => _usePhotoTime;

  /// When the first photo was taken, if it came from the gallery and that
  /// was more than a few minutes ago; logging it for now is the same then.
  DateTime? get takenAt {
    final taken = _photos.isEmpty ? null : _takenAt[_photos.first];
    if (taken == null) return null;
    final apart = DateTime.now().difference(taken).abs();
    return apart > const Duration(minutes: 15) ? taken : null;
  }

  /// The time the meal is logged at.
  DateTime get mealTime => (_usePhotoTime ? takenAt : null) ?? DateTime.now();

  void _changed() {
    if (!_disposed) notifyListeners();
  }

  /// Adds photos whose bytes are on their way and returns their references.
  /// One whose bytes fail to arrive is taken out again.
  List<String> addAll(List<Future<Uint8List>> photos) {
    final saving = [for (final p in photos) PhotoStore.instance.saveLater(p)];
    final refs = [for (final s in saving) s.ref];
    _photos.addAll(refs);
    _arriving.addAll(refs);
    _changed();
    unawaited(() async {
      final failed = <String>{};
      await Future.wait([
        for (final (:ref, :stored) in saving)
          stored
              .catchError((Object e) {
                debugPrint('Photo not added: $e');
                failed.add(ref);
              })
              .whenComplete(() => _arriving.remove(ref)),
      ]);
      if (failed.isNotEmpty) {
        final before = _photos.length;
        _photos.removeWhere(failed.contains);
        if (_photos.length < before) onUnreadable?.call(failed.length);
        if (_photos.isEmpty) _forget();
        _changed();
      }
      if (_photos.isNotEmpty) unawaited(_persist());
    }());
    return refs;
  }

  void setTakenAt(String photo, DateTime taken) {
    if (!_photos.contains(photo)) return;
    _takenAt[photo] = taken;
    _changed();
    if (!_arriving.contains(photo)) unawaited(_persist());
  }

  void setUsePhotoTime(bool value) {
    _usePhotoTime = value;
    _changed();
    unawaited(PhotoTimeSetting.setEnabled(value));
  }

  void setHasLeftovers(bool value) {
    _hasLeftovers = value;
    if (!value) _leftovers.clear();
    _changed();
  }

  void addLeftover(LeftoverPhoto photo) {
    if (_leftovers.length >= maxLeftoverPhotos) return;
    _leftovers.add(photo);
    _changed();
  }

  void removeLeftover(LeftoverPhoto photo) {
    _leftovers.remove(photo);
    _changed();
  }

  /// Moves a photo; the first one is the meal's cover.
  void move(int from, int to) {
    _photos.insert(to, _photos.removeAt(from));
    _changed();
    unawaited(_persist());
  }

  void remove(String photo) {
    if (!_photos.remove(photo)) return;
    if (_photos.isEmpty) _forget();
    _changed();
    unawaited(PhotoStore.instance.delete(photo));
    unawaited(_persist());
  }

  /// Throws the photos away.
  void discard() {
    final photos = List.of(_photos);
    clear();
    for (final photo in photos) {
      unawaited(PhotoStore.instance.delete(photo));
    }
  }

  /// Starts over; the photos now belong to a meal.
  void clear() {
    _photos.clear();
    _forget();
    _changed();
    unawaited(_persist());
  }

  void _forget() {
    note = null;
    _takenAt.clear();
    _hasLeftovers = false;
    _leftovers.clear();
  }

  // Kept on the device -------------------------------------------------------

  /// One write after another, so a late one never undoes a newer one.
  Future<void> _writes = Future.value();

  Future<Box<dynamic>> _box() async => Hive.isBoxOpen(_boxName)
      ? Hive.box<dynamic>(_boxName)
      : await Hive.openBox<dynamic>(_boxName);

  Future<void> _persist() => _writes = _writes.then((_) async {
    try {
      final box = await _box();
      // A photo counts once its bytes are stored.
      final stored = [
        for (final photo in _photos)
          if (!_arriving.contains(photo)) photo,
      ];
      if (stored.isEmpty) {
        await box.deleteAll([_photosKey, _timesKey]);
      } else {
        await box.putAll({
          _photosKey: stored,
          _timesKey: {
            for (final photo in stored)
              if (_takenAt[photo] case final taken?)
                photo: taken.millisecondsSinceEpoch,
          },
        });
      }
    } catch (e) {
      debugPrint('Photos not kept: $e');
    }
  });

  /// Brings back photos that were taken but not analysed before the app
  /// closed.
  Future<void> restore() async {
    try {
      final box = await _box();
      final photos = box.get(_photosKey);
      final times = box.get(_timesKey);
      if (photos is! List || photos.isEmpty) return;
      _photos.insertAll(0, photos.whereType<String>());
      if (times is Map) {
        for (final MapEntry(:key, :value) in times.entries) {
          if (key is String && value is int) {
            _takenAt[key] = DateTime.fromMillisecondsSinceEpoch(value);
          }
        }
      }
      _changed();
    } catch (e) {
      debugPrint('Photos not restored: $e');
    }
  }

  @visibleForTesting
  Future<void> get persisted => _writes;

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }
}
