import 'dart:async';

import 'package:camera/camera.dart' show CameraController, XFile;
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import '../../services/barcode/food_product.dart';
import '../../services/barcode/gtin.dart';
import '../../services/barcode/live_barcode_scanner.dart';
import '../../services/barcode/product_lookup_service.dart';
import '../../services/barcode/scan_region.dart';
import '../../utils/haptics.dart';
import '../../widgets/meal_guide_frame.dart';
import 'camera_controls.dart';
import 'camera_session.dart';

/// Opens [product], with the camera picture its [code] was read in. Completes
/// with whether it was logged once the user is back at the camera.
typedef ProductFound =
    Future<bool> Function(
      FoodProduct product,
      String code,
      Future<Uint8List?> picture,
    );

/// Reads barcodes in the background while the camera shows no photos, looks
/// them up and hands the product over at once.
class BarcodeWatch extends ChangeNotifier {
  BarcodeWatch({
    required this.camera,
    required this.shouldScan,
    required this.language,
    required this.lookingUp,
    required this.onFound,
    required this.onNoProduct,
  });

  final CameraSession camera;

  /// Whether codes count now.
  final bool Function() shouldScan;
  final String Function() language;

  /// The words shown while a product is looked up.
  final String Function() lookingUp;
  final ProductFound onFound;
  final void Function(ProductLookupResult result, String code) onNoProduct;

  final LiveBarcodeScanner _scanner = LiveBarcodeScanner();
  final ProductLookupService lookup = ProductLookupService();

  CameraController? _scanning;
  Future<void> _syncs = Future.value();
  Size? _view;
  EdgeInsets _padding = EdgeInsets.zero;
  bool _busy = false;
  bool _disposed = false;

  String? _lastCode;
  DateTime _lastSeen = DateTime.fromMillisecondsSinceEpoch(0);
  DateTime _quietUntil = DateTime.fromMillisecondsSinceEpoch(0);

  /// The code the guide has closed around while its product is looked up.
  GuideLock? get lock => _lock;
  GuideLock? _lock;

  /// A code without a product whose nutrition label the user photographs
  /// instead; it is ignored, so it does not interrupt again.
  String? get labelCode => _labelCode;
  String? _labelCode;
  set labelCode(String? code) {
    if (_labelCode == code) return;
    _labelCode = code;
    _changed();
  }

  void _changed() {
    if (!_disposed) notifyListeners();
  }

  void _setLock(GuideLock? lock) {
    if (_lock == lock) return;
    _lock = lock;
    _changed();
  }

  /// Loads what the first scan would otherwise wait for.
  void prewarm() {
    _scanner.prewarm();
    unawaited(lookup.prewarm());
  }

  /// How bright the picture is behind the logo.
  ValueListenable<double?> get backdrop => _scanner.backdrop;

  /// Where the preview stands on the screen.
  void setLayout(Size view, EdgeInsets padding) {
    _view = view.isFinite && !view.isEmpty ? view : null;
    _padding = padding;
  }

  /// Starts or stops the scanner to match the screen. Calls run one after
  /// another; repeating one is cheap.
  void sync() => _syncs = _syncs
      .then<void>((_) async {
        final controller = camera.controller;
        if (!shouldScan() || controller == null) return _stop();
        if (_view case final view?) {
          _scanner.setBackdrop(
            CameraLogo.backdropRegion(view, _padding.top),
            view.width / view.height,
          );
          _scanner.setRegion(_guide, view, mirrored: camera.mirrored);
        }
        if (identical(controller, _scanning)) return;
        await _scanner.start(controller, _onCode);
        _scanning = controller;
      })
      .catchError((Object e) => debugPrint('Barcode scanner: $e'));

  Future<void> stop() => _syncs = _syncs
      .then<void>((_) => _stop())
      .catchError((Object e) => debugPrint('Barcode scanner: $e'));

  Future<void> _stop() async {
    if (_scanning == null) return;
    _scanning = null;
    await _scanner.stop();
  }

  Rect? get _guide => switch (_view) {
    final view? => MealGuideOverlay.guideRect(view, _padding),
    null => null,
  };

  static bool _isValid(ScannedBarcode barcode) => barcode.format == 'UPCE'
      ? expandUpcE(barcode.code) != null
      : isValidGtin(barcode.code);

  /// Only a code shown inside the guide frame counts, so a package in the
  /// background of a meal photo does not open its product.
  bool _inGuide(ScannedBarcode barcode) {
    final bounds = barcode.bounds;
    final view = _view;
    final guide = _guide;
    if (bounds == null || view == null || guide == null) return true;
    return codeInGuide(
      bounds: bounds,
      frameAspect: barcode.frameAspect,
      view: view,
      guide: guide,
      mirrored: camera.mirrored,
    );
  }

  /// Where the guide's corners close around [barcode].
  Rect _lockBox(ScannedBarcode barcode) {
    final guide = _guide ?? Rect.zero;
    final bounds = barcode.bounds;
    final view = _view;
    final onScreen = bounds == null || view == null
        ? null
        : codeOnScreen(
            bounds: bounds,
            frameAspect: barcode.frameAspect,
            view: view,
            mirrored: camera.mirrored,
          );
    return onScreen != null
        ? lockBox(onScreen, Offset.zero & view!)
        : Rect.fromCenter(
            center: guide.center,
            width: guide.width * 0.7,
            height: guide.height * 0.45,
          );
  }

  void _onCode(ScannedBarcode barcode) {
    if (!shouldScan() || !_isValid(barcode) || !_inGuide(barcode)) return;
    final code = barcode.code;
    final now = DateTime.now();
    if (now.isBefore(_quietUntil)) return;
    // A code still in view is handled once; it counts again only after it
    // has been out of view for a moment.
    final stillInView =
        code == _lastCode &&
        now.difference(_lastSeen) < const Duration(seconds: 3);
    _lastCode = code;
    _lastSeen = now;
    if (stillInView || _busy || code == _labelCode) return;
    // The preview stops on the picture the code was read in, so the corners
    // close on the code there instead of chasing it in the live picture.
    // It must happen now, in the scanner's callback: see holdPreview.
    _scanner.holdPreview(true);
    unawaited(_lookUp(barcode));
  }

  Future<void> _lookUp(ScannedBarcode barcode) async {
    _busy = true;
    final code = barcode.code;
    // The lookup goes out first; nothing else may hold it up.
    final looking = lookup.lookup(
      code,
      format: barcode.format,
      language: language(),
    );
    final picture = _scanner.takeFrame();
    Haptics.tick();
    final box = _lockBox(barcode);
    _setLock(GuideLock(box: box, title: lookingUp(), code: code));
    var dismissed = false;
    try {
      final result = await looking;
      // A photo taken or the tab left meanwhile wins over the lookup.
      if (_disposed || !shouldScan()) return;
      final product = result.product;
      if (result.status != ProductLookupStatus.found || product == null) {
        onNoProduct(result, code);
        return;
      }
      _setLock(
        GuideLock(
          box: box,
          title: product.displayName,
          code: code,
          found: true,
        ),
      );
      Haptics.confirm();
      // Once the product has slid over the camera, the picture it was held on
      // plays again behind it, so the camera is live when it closes.
      unawaited(Future.delayed(const Duration(milliseconds: 350), _release));
      dismissed = !await onFound(product, code, picture);
    } finally {
      _release();
      if (dismissed) {
        // Back from the product without logging it: the same code, still in
        // front of the camera, opens it again after a short pause instead of
        // only once it has left the view.
        _lastCode = null;
        _quietUntil = DateTime.now().add(const Duration(seconds: 1));
      } else {
        // Logged, or no product: the code is probably still in front of the
        // camera and must not open the product again until it has left.
        _lastCode = code;
        _lastSeen = DateTime.now();
      }
      _busy = false;
    }
  }

  /// Opens the guide and plays the held preview again, unless the camera was
  /// paused on purpose (tab left, analysis running): that pause stays.
  void _release() {
    if (_disposed) return;
    _setLock(null);
    if (!camera.isPaused) _scanner.holdPreview(false);
  }

  /// The product whose barcode is in a photo; null when there is none or it
  /// has no nutrition values.
  Future<FoodProduct?> productIn(XFile file, Uint8List bytes) async {
    final barcode = await _scanner.decodeImage(file, bytes: bytes);
    if (barcode == null || !_isValid(barcode)) return null;
    final result = await lookup.lookup(
      barcode.code,
      format: barcode.format,
      language: language(),
    );
    return result.status == ProductLookupStatus.found ? result.product : null;
  }

  @override
  void dispose() {
    _disposed = true;
    unawaited(_scanner.dispose());
    super.dispose();
  }
}

/// The product whose barcode is in one of the picked photos; the notes sheet
/// offers its values.
class PhotoBarcode extends ValueNotifier<FoodProduct?> {
  PhotoBarcode() : super(null);

  /// The photo the barcode is in.
  String? photo;
  int _run = 0;

  /// Reads [photos] in order until one names a product. Photos no longer
  /// [wanted] by then do not count.
  Future<void> find(
    List<({String photo, XFile file, Future<Uint8List> bytes})> photos, {
    required BarcodeWatch watch,
    required bool Function(String photo) wanted,
  }) async {
    if (value != null) return;
    final run = _run;
    for (final (:photo, :file, :bytes) in photos) {
      final FoodProduct? product;
      try {
        product = await watch.productIn(file, await bytes);
      } catch (_) {
        continue; // unreadable: the draft says so
      }
      if (run != _run || value != null) return;
      if (product != null && wanted(photo)) {
        this.photo = photo;
        value = product;
        return;
      }
    }
  }

  void clear() {
    _run++;
    photo = null;
    value = null;
  }

  @override
  void dispose() {
    _run++;
    super.dispose();
  }
}
