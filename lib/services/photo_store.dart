import 'dart:convert';
import 'dart:io' show Directory, File, FileSystemException;
import 'dart:math';
import 'dart:ui' as ui;

import 'package:cross_file/cross_file.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/painting.dart';
import 'package:hive/hive.dart';

/// Stores meal photos outside the meal records.
///
/// On the web photos live in a lazy Hive box and meals keep `kphoto:<id>`
/// references, so a photo's bytes load only when it is shown. On phones they
/// are files in the app's documents, and meals keep their path. [read] takes
/// both, and the base64 that old web versions kept in the meal itself.
class PhotoStore {
  static const boxName = 'photos_box';
  static const _refPrefix = 'kphoto:';

  /// Orphans younger than this are kept: they may belong to a capture that
  /// has not been attached to a meal yet.
  static const orphanMinAge = Duration(hours: 1);

  static PhotoStore instance = PhotoStore(null);

  final LazyBox<Uint8List>? _box;

  /// Where photo files live; null on the web.
  final String? _directory;
  final Random _random = Random();

  /// The photos saved last, by reference. They are shown right after they
  /// are taken, and reading them back from IndexedDB took longer than
  /// decoding them.
  final Map<String, Uint8List> _recent = {};
  static const _recentLimit = 6;

  void _remember(String ref, Uint8List bytes) {
    _recent.remove(ref);
    _recent[ref] = bytes;
    if (_recent.length > _recentLimit) _recent.remove(_recent.keys.first);
  }

  PhotoStore(this._box, {String? directory}) : _directory = directory;

  /// Opens the store; with a [directory], new photos become files there.
  static Future<PhotoStore> open({String? directory}) async => PhotoStore(
    await Hive.openLazyBox<Uint8List>(boxName),
    directory: directory,
  );

  static bool isRef(String path) => path.startsWith(_refPrefix);

  static final _photoFile = RegExp(r'^meal_(\d+)[^/\\]*\.jpg$');

  static String _nameOf(String path) => path.split(RegExp(r'[/\\]')).last;

  /// What identifies a photo: a file by its name alone. An iPhone moves the
  /// app's folder with every update, so a path kept in a meal goes stale.
  static String _identity(String path) =>
      isRef(path) || isInlineBase64(path) ? path : _nameOf(path);

  Future<File> _file(String path) async {
    final file = File(path);
    final directory = _directory;
    if (directory == null || await file.exists()) return file;
    return File('$directory/${_nameOf(path)}');
  }

  /// A legacy web photo stored directly in the meal as base64. File paths
  /// always contain a `.` (extension) and URLs a `:`; base64 has neither.
  /// Note JPEG base64 starts with `/9j/`, so a leading `/` proves nothing.
  static bool isInlineBase64(String path) =>
      path.length > 256 &&
      !isRef(path) &&
      !path.contains('.') &&
      !path.contains(':');

  Future<String> save(Uint8List bytes) async {
    final (:ref, :stored) = saveLater(Future.value(bytes));
    await stored;
    return ref;
  }

  /// Photos that have a reference but are still being made or written.
  final Map<String, Future<Uint8List>> _arriving = {};

  /// Gives a photo its reference before its bytes are ready, so a screen can
  /// show its place at once. [read] waits for [bytes]; [stored] completes
  /// once they are kept, and fails (forgetting the photo) when [bytes] does.
  ({String ref, Future<void> stored}) saveLater(Future<Uint8List> bytes) {
    final box = _box;
    if (box == null) throw StateError('Photo store is not open.');
    final id =
        '${DateTime.now().millisecondsSinceEpoch}-${_random.nextInt(0x7FFFFFFF).toRadixString(36)}';
    final directory = _directory;
    final ref = directory == null
        ? '$_refPrefix$id'
        : '$directory/meal_$id.jpg';
    _arriving[ref] = bytes;

    Future<void> store() async {
      try {
        final ready = await bytes;
        // Deleted before it was there.
        if (!_arriving.containsKey(ref)) return;
        _remember(ref, ready);
        if (directory == null) {
          await box.put(id, ready);
        } else {
          await File(ref).writeAsBytes(ready);
        }
        if (!_arriving.containsKey(ref)) await _erase(ref);
      } finally {
        _arriving.remove(ref);
      }
    }

    return (ref: ref, stored: store());
  }

  Future<Uint8List?> read(String path) async {
    if (path.isEmpty) return null;
    if (_recent.remove(path) case final cached?) {
      return _recent[path] = cached;
    }
    if (_arriving[path] case final arriving?) return arriving;
    if (isRef(path)) {
      final bytes = await _box?.get(path.substring(_refPrefix.length));
      if (bytes != null) _remember(path, bytes);
      return bytes;
    }
    if (isInlineBase64(path)) return base64Decode(path);
    if (kIsWeb) return XFile(path).readAsBytes();
    final file = await _file(path);
    return await file.exists() ? file.readAsBytes() : null;
  }

  /// Deletes a photo this store keeps; anything else is left alone.
  Future<void> delete(String path) async {
    _recent.remove(path);
    _arriving.remove(path);
    await _erase(path);
  }

  Future<void> _erase(String path) async {
    if (isRef(path)) {
      await _box?.delete(path.substring(_refPrefix.length));
    } else if (_directory != null && _photoFile.hasMatch(_nameOf(path))) {
      try {
        await File('$_directory/${_nameOf(path)}').delete();
      } on FileSystemException {
        // Already gone.
      }
    }
  }

  /// Deletes those of [paths] that nothing in [referenced] uses.
  Future<void> deleteUnreferenced(
    Iterable<String> paths,
    Set<String> referenced,
  ) async {
    final used = referenced.map(_identity).toSet();
    for (final path in paths) {
      if (!used.contains(_identity(path))) await delete(path);
    }
  }

  /// Deletes stored photos that no meal, pending capture or backup references.
  Future<int> deleteOrphans(Set<String> referencedPaths) async {
    final used = referencedPaths.map(_identity).toSet();
    final cutoff = DateTime.now().subtract(orphanMinAge).millisecondsSinceEpoch;
    bool orphaned(String path, String? takenAt) {
      final createdAt = int.tryParse(takenAt ?? '');
      return createdAt != null &&
          createdAt < cutoff &&
          !used.contains(_identity(path));
    }

    final orphans = [
      for (final key in _box?.keys ?? const [])
        if (orphaned('$_refPrefix$key', '$key'.split('-').first))
          '$_refPrefix$key',
      if (_directory case final directory?)
        await for (final entry in Directory(directory).list())
          if (entry is File &&
              orphaned(
                entry.path,
                _photoFile.firstMatch(_nameOf(entry.path))?.group(1),
              ))
            entry.path,
    ];
    for (final path in orphans) {
      await delete(path);
    }
    return orphans.length;
  }

  /// Image for [path]; [cacheWidth] decodes thumbnails small.
  ImageProvider imageProvider(String path, {int? cacheWidth}) =>
      ResizeImage.resizeIfNeeded(
        cacheWidth,
        null,
        StoredPhotoImage(this, path),
      );
}

class StoredPhotoImage extends ImageProvider<StoredPhotoImage> {
  final PhotoStore store;
  final String path;

  const StoredPhotoImage(this.store, this.path);

  @override
  Future<StoredPhotoImage> obtainKey(ImageConfiguration configuration) =>
      SynchronousFuture(this);

  @override
  ImageStreamCompleter loadImage(
    StoredPhotoImage key,
    ImageDecoderCallback decode,
  ) => MultiFrameImageStreamCompleter(codec: _load(decode), scale: 1.0);

  Future<ui.Codec> _load(ImageDecoderCallback decode) async {
    final bytes = await store.read(path);
    if (bytes == null || bytes.isEmpty) {
      throw StateError(
        'Photo not found: ${path.length > 40 ? '${path.substring(0, 40)}…' : path}',
      );
    }
    return decode(await ui.ImmutableBuffer.fromUint8List(bytes));
  }

  @override
  bool operator ==(Object other) =>
      other is StoredPhotoImage && other.path == path && other.store == store;

  @override
  int get hashCode => Object.hash(path, store);
}
