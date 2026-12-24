import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart' show compute;
import 'package:image/image.dart' as img;

import 'jpeg_header.dart';

/// Longest side of a stored photo, the most the analysis uses.
const _maxDimension = 1536;

/// A photo as it is stored: a JPEG of at most [_maxDimension] px, upright and
/// without metadata. The system's decoder reads it at that size, which is
/// many times quicker than decoding all of it, and an isolate encodes it.
/// Throws when the system cannot read the photo.
Future<Uint8List> downscaleForStorage(Uint8List bytes) async {
  final header = readJpegHeader(bytes);
  if (header != null &&
      header.orientation <= 1 &&
      header.maxDim <= _maxDimension) {
    return bytes;
  }
  return _shrink(bytes, _maxDimension, 85);
}

/// Native builds take the picture with the camera plugin.
Future<Uint8List?> capturePreviewForStorage({required bool mirrored}) async =>
    null;

/// A JPEG of at most [maxDimension] px for the analysis; null when the system
/// cannot read the photo.
Future<Uint8List?> downscaleForAnalysis(
  Uint8List bytes,
  int maxDimension,
) async {
  final header = readJpegHeader(bytes);
  if (header != null &&
      header.orientation <= 1 &&
      header.maxDim <= maxDimension) {
    return bytes;
  }
  try {
    return await _shrink(bytes, maxDimension, 82);
  } catch (_) {
    return null;
  }
}

Future<Uint8List> _shrink(
  Uint8List bytes,
  int maxDimension,
  int quality,
) async {
  final codec = await ui.instantiateImageCodecWithSize(
    await ui.ImmutableBuffer.fromUint8List(bytes),
    getTargetSize: (width, height) {
      final longest = width > height ? width : height;
      if (longest <= maxDimension) return const ui.TargetImageSize();
      return width >= height
          ? ui.TargetImageSize(width: maxDimension)
          : ui.TargetImageSize(height: maxDimension);
    },
  );
  try {
    final image = (await codec.getNextFrame()).image;
    try {
      final pixels = await image.toByteData();
      return await compute(_encode, (
        pixels!.buffer.asUint8List(),
        image.width,
        image.height,
        quality,
      ));
    } finally {
      image.dispose();
    }
  } finally {
    codec.dispose();
  }
}

Uint8List _encode((Uint8List, int, int, int) job) {
  final (pixels, width, height, quality) = job;
  return img.encodeJpg(
    img.Image.fromBytes(
      width: width,
      height: height,
      bytes: pixels.buffer,
      numChannels: 4,
    ),
    quality: quality,
  );
}
