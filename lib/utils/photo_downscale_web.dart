import 'dart:js_interop';
import 'dart:typed_data';

import 'app_logger.dart';
import 'jpeg_header.dart';
import 'photo_time.dart';

@JS('kaloratDownscaleJpeg')
external JSPromise<JSUint8Array> _downscaleJpeg(
  JSUint8Array bytes,
  int maxDimension,
  double quality,
);

@JS('kaloratCapturePreview')
external JSPromise<JSUint8Array?> _capturePreview(
  int maxDimension,
  double quality,
  bool mirrored,
);

/// Longest side of stored web photos, aligned with Gemini's 1536 px limit so
/// stored photos do not need a second decode + re-encode before upload.
const _maxDimension = 1536;
const _storageQuality = 0.85;
const _passthroughMaxBytes = 350 * 1024;

/// The frame the camera preview shows now, as a photo the size it is stored
/// at; null when there is no playing preview. The camera plugin's
/// takePicture encodes the full camera frame, which [downscaleForStorage]
/// then decoded and encoded again while the shutter spun. [mirrored] when
/// the preview is mirrored, as the plugin's pictures are.
Future<Uint8List?> capturePreviewForStorage({required bool mirrored}) async {
  try {
    return (await _capturePreview(
      _maxDimension,
      _storageQuality,
      mirrored,
    ).toDart)?.toDart;
  } catch (e) {
    AppLogger.warning('PhotoDownscale', 'Preview capture failed: $e');
    return null;
  }
}

/// A photo as it is stored: a JPEG of at most [_maxDimension] px, upright and
/// without metadata, made by the browser off the main thread. A photo that is
/// that already stays as it is, and so does one the browser cannot make
/// smaller. Throws a [FormatException] when the browser cannot read it, such
/// as HEIC in Chrome.
Future<Uint8List> downscaleForStorage(Uint8List bytes) async {
  final info = readJpegHeader(bytes);
  if (info != null &&
      info.orientation <= 1 &&
      info.maxDim <= _maxDimension &&
      bytes.length <= _passthroughMaxBytes) {
    return bytes;
  }
  try {
    final result = (await _downscaleJpeg(
      bytes.toJS,
      _maxDimension,
      _storageQuality,
    ).toDart).toDart;
    if (result.isNotEmpty && result.length < bytes.length) return result;
  } catch (e) {
    AppLogger.warning('PhotoDownscale', 'Keeping original photo: $e');
  }
  if (bytes.length < 12 || isIsobmffBytes(bytes)) {
    throw const FormatException('Photo format not supported');
  }
  return bytes;
}

/// A JPEG of at most [maxDimension] px for the analysis, made by the browser
/// off the main thread. Skips decode/re-encode when the photo is already an
/// upright JPEG within [maxDimension]. Null when the browser can't decode.
Future<Uint8List?> downscaleForAnalysis(
  Uint8List bytes,
  int maxDimension,
) async {
  final info = readJpegHeader(bytes);
  if (info != null && info.orientation <= 1 && info.maxDim <= maxDimension) {
    return bytes;
  }
  try {
    final result = (await _downscaleJpeg(
      bytes.toJS,
      maxDimension,
      0.82,
    ).toDart).toDart;
    return result.isEmpty ? null : result;
  } catch (e) {
    AppLogger.warning('PhotoDownscale', 'Browser resize failed: $e');
    return null;
  }
}
