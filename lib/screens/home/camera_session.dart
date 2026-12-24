import 'dart:async';
import 'dart:typed_data';

import 'package:camera/camera.dart';
import 'package:flutter/material.dart';
import 'package:permission_handler/permission_handler.dart';

import '../../utils/photo_downscale.dart';
import '../../utils/platform_utils.dart';
import '../../utils/web_cameras.dart';
import 'camera_switch_veil.dart';

/// The last picture of the preview, softened, laid over it while the camera
/// starts again (see [CameraSwitchVeil]).
class PreviewVeil {
  final Uint8List picture;
  final bool mirrored;
  final bool fadeIn;
  final bool reveal;

  const PreviewVeil(
    this.picture, {
    required this.mirrored,
    required this.fadeIn,
    this.reveal = false,
  });

  PreviewVeil get revealed =>
      PreviewVeil(picture, mirrored: mirrored, fadeIn: fadeIn, reveal: true);
}

/// The camera of the home screen: opens it, pauses and resumes its preview,
/// switches between back and front, and holds its torch, zoom and focus.
/// Listeners are told of every change a widget may show.
class CameraSession extends ChangeNotifier {
  CameraSession({
    required this.shouldPlay,
    required this.precache,
    required this.beforeStop,
    required this.onReady,
  });

  /// Whether the preview should run now; null leaves it as it is.
  final bool? Function() shouldPlay;

  /// Decodes an image ahead of showing it.
  final Future<void> Function(ImageProvider image) precache;

  /// Awaited before the camera is paused or closed.
  final Future<void> Function() beforeStop;

  /// The preview plays (again).
  final VoidCallback onReady;

  CameraController? _controller;
  List<CameraDescription>? _cameras;
  int? _cameraIndex;
  bool _permitted = false;
  bool _ready = false;
  bool _paused = false;
  bool _starting = false;
  bool _switching = false;
  bool _torchOn = false;
  bool _torchAvailable = true;
  bool _disposed = false;
  int _startCount = 0;
  PreviewVeil? _veil;
  Future<void> _syncs = Future.value();

  /// The web cameras came from [quickWebCameras].
  bool _usingQuickCameras = false;
  bool _quickCamerasFailed = false;

  bool get permitted => _permitted;

  /// The open camera, or null while there is none to show.
  CameraController? get controller {
    final controller = _controller;
    return _ready && controller != null && controller.value.isInitialized
        ? controller
        : null;
  }

  bool get isPaused => _paused;
  bool get isSwitching => _switching;
  bool get torchOn => _torchOn;
  bool get torchAvailable => _torchAvailable;
  bool get canSwitch => (_cameras?.length ?? 0) > 1 && !_switching;

  /// The device has no camera the app can use.
  bool get hasNoCamera => _cameras?.isEmpty ?? false;

  PreviewVeil? get veil => _veil;

  /// Counts the times a camera was opened: a new one needs a new preview.
  int get startCount => _startCount;

  /// Whether the preview shows the camera mirrored. The web plugin mirrors
  /// every camera whose track does not say it faces back (a laptop's webcam
  /// too), so there the preview itself is asked; a code's box landed on the
  /// wrong side of a mirrored preview.
  bool get mirrored =>
      previewMirrored() ??
      _controller?.description.lensDirection == CameraLensDirection.front;

  void _change(VoidCallback change) {
    change();
    if (!_disposed) notifyListeners();
  }

  // Opening and closing ------------------------------------------------------

  /// Opens the camera, asking for permission first; does nothing when it is
  /// open already.
  Future<void> start({bool restart = false}) async {
    if (_starting || _disposed) return;
    if (!restart && (_controller?.value.isInitialized ?? false)) {
      _change(() => _permitted = _ready = true);
      return;
    }

    _starting = true;
    var retry = false;
    try {
      final permitted =
          PlatformUtils.isWeb || (await Permission.camera.request()).isGranted;
      _change(() => _permitted = permitted);
      if (!permitted) return;

      if (_cameras == null || restart) _cameras = await _findCameras();
      if (_cameras!.isEmpty) {
        _change(() => _ready = false);
        return;
      }
      await _release();
      _cameraIndex ??= 0;
      await _open(_cameras![_cameraIndex!]);
    } catch (e) {
      debugPrint('Camera did not start: $e');
      retry = _dropQuickCameras();
      if (!retry) _change(() => _ready = false);
    } finally {
      _starting = false;
    }
    if (retry) await start(restart: true);
  }

  Future<void> switchCamera() async {
    if (!canSwitch || _starting) return;
    _starting = true;
    var retry = false;
    _change(() => _switching = true);
    // The old preview keeps playing under the cover while it fades in.
    await _cover(fadeIn: true);
    if (_veil != null) {
      await Future<void>.delayed(CameraSwitchVeil.coverDuration);
    }
    try {
      if (_torchOn) await setTorch(false);
      await _release();
      _cameraIndex = (_cameraIndex! + 1) % _cameras!.length;
      await _open(_cameras![_cameraIndex!]);
    } catch (e) {
      debugPrint('Camera did not switch: $e');
      _veil = null;
      retry = _dropQuickCameras();
    } finally {
      _starting = false;
      _change(() => _switching = false);
    }
    if (retry) await start(restart: true);
  }

  /// Gives the camera back while the app is in the background.
  Future<void> suspend() async {
    if (_controller?.value.isInitialized ?? false) await _release();
  }

  Future<void> _release() async {
    final controller = _controller;
    if (controller == null) return;
    _controller = null;
    _change(() => _ready = _torchOn = _canZoom = false);
    await beforeStop();
    await controller.dispose().catchError((Object _) {});
  }

  Future<void> _open(CameraDescription camera) async {
    final controller = await _createController(camera);
    if (_disposed) return controller.dispose();
    _controller = controller;
    _change(() {
      _ready = true;
      _paused = false;
      _startCount++;
    });
    onReady();
    unawaited(_reveal());
    // The picture does not wait for what the camera can do.
    await _readAbilities(controller);
  }

  /// The back camera first, then the front one. On the web they come from
  /// [quickWebCameras] when possible: the plugin's own list opens every
  /// camera of the phone one after the other, which made the first picture
  /// late.
  Future<List<CameraDescription>> _findCameras() async {
    if (PlatformUtils.isWeb && !_quickCamerasFailed) {
      final quick = await quickWebCameras();
      if (quick != null) {
        _usingQuickCameras = true;
        return quick;
      }
    }
    _usingQuickCameras = false;
    for (var attempt = 0; ; attempt++) {
      try {
        final all = await availableCameras();
        final filtered = [
          for (final direction in [
            CameraLensDirection.back,
            CameraLensDirection.front,
          ])
            ?all.where((c) => c.lensDirection == direction).firstOrNull,
        ];
        return filtered.isNotEmpty ? filtered : all;
      } catch (e) {
        debugPrint('Error accessing cameras: $e');
        // The web camera is sometimes still held by the previous page.
        if (!PlatformUtils.isWeb || attempt > 0) return [];
        await Future<void>.delayed(const Duration(milliseconds: 350));
      }
    }
  }

  /// A kept camera id that no longer opens: forget the kept ids and find
  /// the cameras the plugin's way. True when the caller should retry.
  bool _dropQuickCameras() {
    if (!_usingQuickCameras) return false;
    forgetQuickWebCameras();
    _usingQuickCameras = false;
    _quickCamerasFailed = true;
    _cameras = null;
    return true;
  }

  Future<CameraController> _createController(CameraDescription camera) async {
    Object? lastError;
    for (final preset in [ResolutionPreset.veryHigh, ResolutionPreset.high]) {
      final controller = CameraController(
        camera,
        preset,
        enableAudio: false,
        // The format of the image stream the barcode scanner reads (ML Kit
        // takes NV21 on Android, BGRA on iOS). Photos are JPEG either way.
        imageFormatGroup: PlatformUtils.isAndroid
            ? ImageFormatGroup.nv21
            : PlatformUtils.isIOS
            ? ImageFormatGroup.bgra8888
            : ImageFormatGroup.jpeg,
      );
      try {
        await controller.initialize();
        return controller;
      } catch (e) {
        lastError = e;
        // The web plugin throws when it disposes a camera that never got a
        // stream; that must not keep the next preset from being tried.
        await controller.dispose().catchError((Object _) {});
      }
    }
    throw CameraException('cameraInitFailed', 'No resolution: $lastError');
  }

  // Playing and pausing ------------------------------------------------------

  /// Plays or pauses the preview as [shouldPlay] asks. Behind the photo
  /// review the live preview would only cost frames (on an iPhone it is drawn
  /// into a canvas each frame, which made taps on the review screen lag).
  /// Calls run one after another, so quick swipes back and forth end in the
  /// state of the last one.
  void sync() {
    _syncs = _syncs
        .then<void>((_) async {
          if (_disposed || !(_controller?.value.isInitialized ?? false)) return;
          final play = shouldPlay();
          if (play == null || play != _paused) return;
          await (play ? resume() : pause());
        })
        .catchError((Object e) => debugPrint('Camera preview: $e'));
  }

  Future<void> pause() async {
    final controller = _controller;
    if (controller == null || !controller.value.isInitialized || _paused) {
      return;
    }
    if (_torchOn) await setTorch(false);
    await beforeStop();
    // A paused preview keeps its last frame, sharp; the soft cover hides
    // that until the camera plays again.
    await _cover();
    try {
      await controller.pausePreview();
      _paused = true;
    } catch (_) {}
  }

  Future<void> resume() async {
    final controller = _controller;
    if (controller == null || !controller.value.isInitialized) return start();
    if (!_paused) return;
    try {
      await controller.resumePreview();
      _paused = false;
      unawaited(_reveal());
      onReady();
    } catch (_) {
      await start(restart: true);
    }
  }

  /// Lays the last picture of the preview, softened, over it, until
  /// [_reveal] fades it into the live picture. Web only; the snapshot takes a
  /// few milliseconds. With [fadeIn] the cover fades in over the playing
  /// preview, and the caller waits [CameraSwitchVeil.coverDuration] before
  /// the preview goes away.
  Future<void> _cover({bool fadeIn = false}) async {
    final picture = await previewSnapshot();
    if (_disposed || picture == null) return;
    // Decoded before it shows, so it does not pop in; a slow decode does not
    // hold the cover up.
    await precache(
      MemoryImage(picture),
    ).timeout(const Duration(milliseconds: 120)).catchError((Object _) {});
    _change(
      () => _veil = PreviewVeil(picture, mirrored: mirrored, fadeIn: fadeIn),
    );
  }

  /// Fades the cover out once the preview shows a new frame.
  Future<void> _reveal() async {
    final veil = _veil;
    if (veil == null) return;
    await previewNextFrame();
    if (identical(_veil, veil)) _change(() => _veil = veil.revealed);
  }

  /// The cover of [picture] has faded out.
  void removeVeil(Uint8List picture) {
    if (identical(_veil?.picture, picture)) _change(() => _veil = null);
  }

  // Pictures -----------------------------------------------------------------

  /// Takes a picture. Completes as soon as the camera has it, with its bytes
  /// still on their way, so the preview may stop then.
  Future<({Future<Uint8List> bytes})> takePicture() async {
    final controller = this.controller;
    if (controller == null) throw StateError('Camera is not open.');
    if (!PlatformUtils.isWeb) {
      return (bytes: (await controller.takePicture()).readAsBytes());
    }
    final preview = capturePreviewForStorage(mirrored: mirrored);
    return (
      bytes: preview.then(
        (bytes) async =>
            bytes ??
            await downscaleForStorage(
              await (await controller.takePicture()).readAsBytes(),
            ),
      ),
    );
  }

  // Torch, zoom and focus ----------------------------------------------------

  double _minZoom = 1;
  double _maxZoom = 1;
  double _zoom = 1;
  double _pinchedFrom = 1;
  bool _canZoom = false;
  bool _pinching = false;
  bool _canFocus = !PlatformUtils.isWeb;
  Offset? _focusedAt;
  Timer? _focusTimer;

  /// The zoom to show while two fingers change it.
  double? get shownZoom => _pinching && _canZoom ? _zoom : null;

  /// Where the preview was tapped to focus, for as long as it is marked.
  Offset? get focusedAt => _focusedAt;

  Future<void> _readAbilities(CameraController controller) async {
    var canZoom = false;
    var hasTorch = true;
    try {
      final [min, max] = await Future.wait([
        controller.getMinZoomLevel(),
        controller.getMaxZoomLevel(),
      ]);
      canZoom = max > min;
      if (canZoom) {
        _minZoom = min;
        _maxZoom = max;
        _zoom = _zoom.clamp(min, max);
        if ((_zoom - 1).abs() > 0.001) await controller.setZoomLevel(_zoom);
      }
    } catch (_) {
      canZoom = false;
    }
    if (PlatformUtils.isWeb) {
      // The plugin's torch check fails on every iPhone; the preview's
      // camera is asked once it plays.
      hasTorch = previewTorchAvailable() ?? false;
      unawaited(_checkWebTorch());
    } else {
      try {
        await controller.setFlashMode(FlashMode.off);
      } catch (_) {
        hasTorch = false;
      }
    }
    if (!identical(controller, _controller)) return;
    _change(() {
      _canZoom = canZoom;
      _torchAvailable = hasTorch;
      _torchOn = false;
    });
  }

  /// Whether the camera that now plays has a torch, once it shows a frame.
  Future<void> _checkWebTorch() async {
    await previewNextFrame();
    final available = previewTorchAvailable();
    if (available == null || available == _torchAvailable) return;
    _change(() => _torchAvailable = available);
  }

  Future<void> setTorch(bool on) async {
    final controller = _controller;
    if (controller == null ||
        !controller.value.isInitialized ||
        !_torchAvailable) {
      return;
    }
    try {
      // Null where the plugin switches it (native builds).
      final switched = await setPreviewTorch(on);
      if (switched == null) {
        await controller.setFlashMode(on ? FlashMode.torch : FlashMode.off);
      } else if (!switched) {
        throw StateError('Torch not switched');
      }
      _change(() => _torchOn = on);
    } catch (_) {
      _change(() {
        _torchOn = false;
        // A torch that would not go on is shown as unavailable; one that
        // would not go off (the camera stopped) stays usable.
        if (on) _torchAvailable = false;
      });
    }
  }

  void startPinch() => _pinchedFrom = _zoom;

  Future<void> pinch(double scale) async {
    final controller = _controller;
    if (controller == null || !controller.value.isInitialized || !_canZoom) {
      return;
    }
    final zoom = (_pinchedFrom * scale).clamp(_minZoom, _maxZoom);
    if ((zoom - _zoom).abs() < 0.01) return;
    try {
      await controller.setZoomLevel(zoom);
      _change(() {
        _zoom = zoom;
        _pinching = true;
      });
    } catch (_) {
      _change(() => _canZoom = false);
    }
  }

  void endPinch() => _change(() => _pinching = false);

  /// Focuses on [point], given in fractions of the camera picture, and marks
  /// it [at] on the screen for a moment.
  Future<void> focus(Offset point, {required Offset at}) async {
    final controller = _controller;
    if (controller == null || !controller.value.isInitialized || !_canFocus) {
      return;
    }
    _focusTimer?.cancel();
    _change(() => _focusedAt = at);
    try {
      await controller.setFocusMode(FocusMode.auto);
    } catch (_) {}
    try {
      await controller.setFocusPoint(point);
    } catch (_) {
      _change(() {
        _canFocus = false;
        _focusedAt = null;
      });
      return;
    }
    _focusTimer = Timer(
      const Duration(milliseconds: 850),
      () => _change(() => _focusedAt = null),
    );
  }

  /// For the diagnostics panel (five taps on the logo).
  List<String> describe() {
    final value = _controller?.value;
    return [
      if (value != null && value.isInitialized) ...[
        'camera aspect ${value.aspectRatio} previewSize ${value.previewSize}',
        'orientation ${value.deviceOrientation} paused $_paused',
      ] else
        'camera not initialized',
      'started $_startCount times',
    ];
  }

  @override
  void dispose() {
    _disposed = true;
    _focusTimer?.cancel();
    final controller = _controller;
    _controller = null;
    unawaited(beforeStop().whenComplete(() => controller?.dispose()));
    super.dispose();
  }
}
