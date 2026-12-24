import 'dart:async';
import 'dart:typed_data';

import 'package:flutter/foundation.dart' show ValueListenable;
import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';
import 'package:provider/provider.dart';

import '../extensions/l10n_extension.dart';
import '../extensions/validation_l10n.dart';
import '../models/models.dart';
import '../providers/app_provider.dart';
import '../services/barcode/food_product.dart';
import '../services/barcode/product_lookup_service.dart';
import '../services/gemini_service.dart';
import '../services/hints/first_use_hints.dart';
import '../services/offline_queue_service.dart';
import '../services/photo_store.dart';
import '../theme/app_typography.dart';
import '../utils/analysis_error_message.dart';
import '../utils/analysis_parser.dart';
import '../utils/analysis_tracker.dart';
import '../utils/camera_diagnostics.dart';
import '../utils/haptics.dart';
import '../utils/photo_downscale.dart';
import '../utils/photo_time.dart';
import '../utils/platform_utils.dart';
import '../utils/save_photo.dart';
import '../widgets/app_toast.dart';
import '../widgets/common/adaptive.dart';
import '../widgets/leftovers_section.dart';
import '../widgets/widgets.dart';
import 'home/analyzing_view.dart';
import 'home/barcode_watch.dart';
import 'home/camera_controls.dart';
import 'home/camera_diagnostics_dialog.dart';
import 'home/camera_permission_request.dart';
import 'home/camera_preview_area.dart';
import 'home/camera_session.dart';
import 'home/camera_switch_veil.dart';
import 'home/meal_context_sheet.dart';
import 'home/photo_draft.dart';
import 'home/photo_review_view.dart';
import 'home/photo_viewer.dart';
import 'home/quick_log_sheet.dart';
import 'meal_detail_screen.dart';

/// The camera tab: take or pick photos of a meal, scan a barcode or describe
/// it, and have it analysed.
///
/// [CameraSession] runs the camera, [PhotoDraft] holds the photos and
/// [BarcodeWatch] reads codes; this screen shows them and starts the analysis.
class HomeScreen extends StatefulWidget {
  final bool isActive;
  final ValueListenable<bool>? activeListenable;

  /// Set to true while two fingers pinch the preview, so the tab pager does
  /// not take the gesture.
  final ValueNotifier<bool>? pagingLock;

  const HomeScreen({
    super.key,
    this.isActive = true,
    this.activeListenable,
    this.pagingLock,
    this.cameraShown,
    this.quickLogRequest,
  });

  /// Told whether the camera picture is on the page, and not photos.
  final ValueNotifier<bool>? cameraShown;

  /// Fires when the app icon's menu asks for the quick log.
  final Listenable? quickLogRequest;

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen>
    with WidgetsBindingObserver, AutomaticKeepAliveClientMixin {
  late final PhotoDraft _draft = PhotoDraft(
    onUnreadable: (_) => _showMessage(context.l10n.unsupportedPhotoFormat),
  );
  late final CameraSession _camera = CameraSession(
    shouldPlay: _cameraShouldPlay,
    precache: (image) => precacheImage(image, context),
    beforeStop: () => _barcodes.stop(),
    onReady: () {
      _barcodes.prewarm();
      _barcodes.sync();
    },
  );
  late final BarcodeWatch _barcodes = BarcodeWatch(
    camera: _camera,
    shouldScan: _shouldScan,
    language: () => context.read<AppProvider>().language,
    lookingUp: () => context.l10n.barcodeLookingUp,
    onFound: _openScannedProduct,
    onNoProduct: _offerLabelPhoto,
  );
  final PhotoBarcode _photoBarcode = PhotoBarcode();

  // What the running analysis has found so far, for the analysing view.
  final AnalysisTracker _tracker = AnalysisTracker();
  bool _isAnalyzing = false;
  ImageProvider? _analysisPhoto;

  bool _isCapturing = false;
  bool _quickLogOpen = false;

  /// The camera shows again to add a photo to the ones already taken.
  bool _isTakingMore = false;
  bool _showCameraHint = !FirstUseHints.seen(FirstUseHint.camera);
  bool _routeIsCurrent = true;
  Size? _previewSize;

  bool get _tabIsActive => widget.activeListenable?.value ?? widget.isActive;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    widget.activeListenable?.addListener(_onTabActivity);
    widget.quickLogRequest?.addListener(_showQuickLog);
    for (final part in [_draft, _camera, _barcodes]) {
      part.addListener(_rebuild);
    }
    // Elsewhere the camera starts when its tab is first selected.
    if (_tabIsActive) unawaited(_startCamera());
    unawaited(_draft.restore());
  }

  void _rebuild() {
    if (mounted) setState(() {});
  }

  @override
  void setState(VoidCallback fn) {
    super.setState(fn);
    widget.cameraShown?.value = _cameraShows;
  }

  /// The browser is asked for the camera only once the user wants it.
  Future<void> _startCamera() async {
    if (PlatformUtils.isWeb &&
        !await context.read<AppProvider>().hasCameraPermission()) {
      return;
    }
    if (mounted) await _camera.start();
  }

  void _onTabActivity() {
    if (!_tabIsActive) _barcodes.labelCode = null;
    if (_tabIsActive && _camera.controller == null) {
      unawaited(_camera.start());
    } else {
      _camera.sync();
    }
  }

  @override
  void didUpdateWidget(covariant HomeScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.isActive != widget.isActive) _onTabActivity();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (PlatformUtils.isWeb) return;
    if (state == AppLifecycleState.inactive) {
      unawaited(_camera.suspend());
    } else if (state == AppLifecycleState.resumed && _tabIsActive) {
      unawaited(_camera.start());
    }
  }

  @override
  void dispose() {
    if (_isAnalyzing) context.read<AppProvider>().setMealAnalysisActive(false);
    WidgetsBinding.instance.removeObserver(this);
    widget.activeListenable?.removeListener(_onTabActivity);
    widget.quickLogRequest?.removeListener(_showQuickLog);
    _logoTapTimer?.cancel();
    _camera.dispose();
    _barcodes.dispose();
    _draft.dispose();
    _photoBarcode.dispose();
    _tracker.dispose();
    super.dispose();
  }

  bool get _cameraShows => _draft.isEmpty || _isTakingMore;

  bool? _cameraShouldPlay() {
    if (!_tabIsActive) return false;
    // The analysis pauses the camera itself.
    return _isAnalyzing ? null : _cameraShows;
  }

  bool _shouldScan() =>
      mounted &&
      _routeIsCurrent &&
      _tabIsActive &&
      _camera.controller != null &&
      !_camera.isPaused &&
      _draft.isEmpty &&
      !_isAnalyzing;

  // Photos -------------------------------------------------------------------

  Future<void> _capturePhoto() async {
    if (_camera.controller == null || _isCapturing) return;
    if (_draft.photos.length >= PhotoDraft.maxPhotos) {
      _showMessage(context.l10n.rateLimitPhotos);
      return;
    }
    setState(() => _isCapturing = true);
    try {
      final picture = await _camera.takePicture();
      _draft.addAll([picture.bytes]);
    } catch (e) {
      debugPrint('Capture error: $e');
    } finally {
      if (mounted) setState(() => _isCapturing = false);
    }
  }

  Future<void> _pickFromGallery() async {
    // The originals: the picker's own resize is slow and drops when the photo
    // was taken.
    final files = await ImagePicker().pickMultiImage(
      requestFullMetadata: false,
    );
    if (!mounted) return;
    if (files.isEmpty) {
      if (_draft.isEmpty) unawaited(_camera.start());
      return;
    }
    if (_draft.photos.length + files.length > PhotoDraft.maxPhotos) {
      _showMessage(context.l10n.rateLimitPhotos);
      return;
    }

    // The review shows at once; the photos arrive in it as they are ready.
    final originals = [for (final file in files) file.readAsBytes()];
    final stored = [
      for (final original in originals) original.then(downscaleForStorage),
    ];
    _isTakingMore = false;
    final photos = _draft.addAll(stored);
    for (final (i, original) in originals.indexed) {
      unawaited(
        original
            .then((bytes) {
              final taken = photoTakenAt(bytes);
              if (taken != null) _draft.setTakenAt(photos[i], taken);
            })
            .catchError((Object _) {}),
      );
    }
    // A barcode in them is looked for once they are all on the screen.
    await Future.wait([
      for (final photo in stored)
        photo.then<void>((_) {}, onError: (Object _) {}),
    ]);
    if (!mounted) return;
    await _photoBarcode.find(
      [
        for (final (i, photo) in photos.indexed)
          (photo: photo, file: files[i], bytes: originals[i]),
      ],
      watch: _barcodes,
      wanted: _draft.contains,
    );
  }

  void _removePhoto(String photo) {
    if (photo == _photoBarcode.photo) _photoBarcode.clear();
    _draft.remove(photo);
    if (_draft.isEmpty) _backToCamera();
  }

  Future<void> _discardPhotos() async {
    final l10n = context.l10n;
    final confirmed = await showConfirmDialog(
      context,
      title: l10n.discardPhotos,
      message: l10n.discardPhotosConfirm,
      confirmLabel: l10n.discard,
      destructive: true,
    );
    if (!confirmed) return;
    _draft.discard();
    _backToCamera();
  }

  /// Ready for the next meal.
  void _startOver() {
    _draft.clear();
    _backToCamera();
  }

  void _backToCamera() {
    if (!mounted) return;
    setState(() => _isTakingMore = false);
    _barcodes.labelCode = null;
    _photoBarcode.clear();
    if (_tabIsActive && _camera.controller == null) unawaited(_camera.start());
  }

  Future<void> _openPhoto(int index) async {
    final photos = _draft.photos;
    if (index < 0 || index >= photos.length) return;
    await showPhotoViewer(
      context,
      images: [for (final photo in photos) _imageOf(photo)],
      initialIndex: index,
      heroTag: (i) => PhotoReviewView.heroTag(photos[i]),
      onSave: (i) => savePhotoToGallery(context, photos[i]),
      onDelete: (i) async => _removePhoto(photos[i]),
    );
  }

  Future<void> _addLeftover(ImageSource source) async {
    final leftover = await pickLeftoverPhoto(source);
    if (leftover != null && mounted) _draft.addLeftover(leftover);
  }

  ImageProvider _imageOf(String photo, {int? width}) =>
      PhotoStore.instance.imageProvider(photo, cacheWidth: width);

  /// The screen's width in device pixels: the most a full-width photo needs.
  int get _screenWidth =>
      (MediaQuery.sizeOf(context).width *
              MediaQuery.devicePixelRatioOf(context))
          .round();

  /// Shows the camera again to add another photo.
  void _takeMore() {
    setState(() => _isTakingMore = true);
    if (_camera.controller == null) unawaited(_camera.start());
  }

  Future<void> _backToReview() async {
    setState(() => _isTakingMore = false);
    if (_camera.torchOn) await _camera.setTorch(false);
  }

  // Analysis -----------------------------------------------------------------

  Future<void> _askAndAnalyze() async {
    final answer = await showMealContextSheet(
      context,
      initialText: _draft.note,
      barcode: _photoBarcode,
      allowBackground: _draft.leftovers.isEmpty,
    );
    // Only when one of its buttons was tapped.
    if (answer == null || !mounted) return;
    final product = _photoBarcode.value;
    if (answer.useBarcode && product != null) {
      return _openPhotoProduct(product);
    }
    _draft.note = answer.context;
    await _analyzeMeal(note: answer.context, background: answer.background);
  }

  Future<void> _analyzeMeal({String? note, bool background = false}) async {
    // Without a photo the description is the whole input.
    if (_draft.isEmpty && (note?.trim().isEmpty ?? true)) return;

    final l10n = context.l10n;
    final provider = context.read<AppProvider>();
    final canAnalyzeNow = provider.isOnline && provider.apiKey.isNotEmpty;

    // Leftover photos are not kept, so only an analysis that runs now can
    // use them.
    if (_draft.leftovers.isNotEmpty && (background || !canAnalyzeNow)) {
      _showMessage(l10n.leftoversNeedOnline);
      return;
    }

    final mealId = DateTime.now().millisecondsSinceEpoch.toString();
    final loggedAt = _draft.mealTime;
    final foreground = canAnalyzeNow && !background;
    // The meal is kept before a foreground analysis too: if the app closes
    // meanwhile, the next start analyses it instead of losing it. The claim
    // keeps the queue from doing that in parallel.
    if (foreground) OfflineQueueService.claim(mealId);
    await provider.saveMeal(
      MealModel(
        id: mealId,
        timestamp: loggedAt,
        photoPaths: _draft.photos,
        isPending: true,
        mealContext: note,
      ),
    );

    if (!foreground) {
      _startOver();
      if (!background) {
        _showMessage(
          provider.isOnline ? l10n.mealSavedNoKey : l10n.offlineMessage,
        );
        return;
      }
      // Online, the analysis runs right away; it does not wait for the app
      // to be opened again.
      _showMessage(
        canAnalyzeNow ? l10n.mealAnalysingBackground : l10n.mealSavedBackground,
        kind: AppToastKind.success,
      );
      if (canAnalyzeNow) unawaited(provider.processOfflineQueue());
      return;
    }

    // Any outcome other than logging the meal (back, discard, error, no food)
    // removes the kept copy, or the queue would analyse and log it later.
    try {
      await _analyzeNow(provider, mealId, loggedAt, note);
    } finally {
      await provider.discardPendingMeal(mealId);
      OfflineQueueService.release(mealId);
      if (mounted && _tabIsActive) unawaited(_camera.resume());
    }
  }

  void _beginAnalysis(AppProvider provider, String? note) {
    final photos = _draft.photos;
    setState(() {
      _isAnalyzing = true;
      _analysisPhoto = photos.isEmpty
          ? null
          : _imageOf(photos.first, width: _screenWidth);
    });
    _tracker.start(
      estimates: (provider.user?.useAccurateMode ?? true)
          ? GeminiService.ensembleSize
          : 1,
      hasPhoto: photos.isNotEmpty,
      description: note,
    );
    provider.setMealAnalysisActive(true);
    // The analysis covers the whole screen; the live preview underneath
    // would only cost frames.
    unawaited(_camera.pause());
  }

  void _endAnalysis(AppProvider provider) {
    if (!mounted || !_isAnalyzing) return;
    setState(() {
      _isAnalyzing = false;
      _analysisPhoto = null;
    });
    provider.setMealAnalysisActive(false);
  }

  Future<void> _analyzeNow(
    AppProvider provider,
    String mealId,
    DateTime loggedAt,
    String? note,
  ) async {
    final l10n = context.l10n;
    void fail(String message) {
      _endAnalysis(provider);
      _showMessage(message, kind: AppToastKind.error);
    }

    _beginAnalysis(provider, note);
    Map<String, dynamic>? result;
    try {
      final events =
          GeminiService(
            apiKey: provider.apiKey,
            language: provider.language,
          ).analyzeMealStream(
            _draft.photos,
            useGrams: provider.user?.useGramsByDefault ?? false,
            mealContext: note,
            useAccurateMode: provider.user?.useAccurateMode ?? true,
            leftoverPaths: [for (final l in _draft.leftovers) l.path],
          );
      await for (final event in events) {
        if (!mounted) return;
        if (event is AnalysisResult) {
          result = event.data;
        } else {
          _tracker.handle(event);
        }
      }
    } catch (e) {
      debugPrint('Analysis stream error: $e');
      return fail(analysisErrorMessage(l10n, e));
    }
    if (!mounted) return;
    if (result == null) return fail(l10n.analysisNoResult);
    if (result['error'] == 'no_food_detected') return _noFood(provider);

    try {
      final parsed = parseAnalysisResult(result);
      // A description with no food in it comes back as zero calories.
      if (_draft.isEmpty && parsed.calories <= 0) return _noFood(provider);
      // The number lands on the photo before the result opens.
      await _tracker.finish(result);
      if (!mounted) return;
      await _showResult(
        provider,
        MealModel(
          id: mealId,
          timestamp: loggedAt,
          photoPaths: _draft.photos,
          mealContext: note,
          mealName: parsed.mealName,
          calories: parsed.calories,
          protein: parsed.protein,
          carbs: parsed.carbs,
          fats: parsed.fats,
          caloriesPer100g: parsed.caloriesPer100g,
          proteinPer100g: parsed.proteinPer100g,
          carbsPer100g: parsed.carbsPer100g,
          fatsPer100g: parsed.fatsPer100g,
          analysisConfidence: parsed.confidence,
          analysisNote: parsed.note,
          caloriesMin: parsed.caloriesMin,
          caloriesMax: parsed.caloriesMax,
          components: parsed.components,
          vitamins: parsed.vitamins,
          minerals: parsed.minerals,
          portionMultiplier: parsed.multiplier,
          portionUnit: parsed.unit,
          quantityPerUnit: parsed.quantityPerUnit,
          isPending: false,
        ),
      );
    } catch (e, stack) {
      debugPrint('Analysis result not shown: $e\n$stack');
      fail(l10n.analysisFailed);
    }
  }

  void _noFood(AppProvider provider) {
    _endAnalysis(provider);
    _showMessage(context.l10n.noFoodDetected);
    _startOver();
  }

  Future<void> _showResult(AppProvider provider, MealModel meal) async {
    final route = MaterialPageRoute<void>(
      builder: (_) => MealDetailScreen(
        meal: meal,
        isNewEntry: true,
        initialMealContext: meal.mealContext,
      ),
    );
    final closed = Navigator.push(context, route);
    // Keep the analysis screen underneath until the result fully covers it;
    // ending it earlier flashes the photo review.
    route.animation?.addStatusListener((status) {
      if (status == AnimationStatus.completed) _endAnalysis(provider);
    });
    await closed;
    _endAnalysis(provider);
    _startOver();
    _confirmLogged(provider.getMealById(meal.id));
  }

  // Products and quick log ---------------------------------------------------

  /// Opens a scanned product as a new entry at once; the camera picture its
  /// code was read in joins it as soon as it is stored.
  Future<bool> _openScannedProduct(
    FoodProduct product,
    String code,
    Future<Uint8List?> picture,
  ) async {
    AppToast.dismiss();
    final provider = context.read<AppProvider>();
    final (ref: photo, :stored) = PhotoStore.instance.saveLater(
      picture.then(
        (bytes) => bytes == null || bytes.isEmpty
            ? throw StateError('No picture of the barcode')
            : bytes,
      ),
    );
    final hasPhoto = stored.then((_) => true, onError: (Object _) => false);
    var meal = await _openProduct(product, code, photo: photo);
    if (meal == null) {
      unawaited(PhotoStore.instance.delete(photo));
      return false;
    }
    if (!await hasPhoto) {
      meal = meal.copyWith(photoPaths: [...meal.photoPaths]..remove(photo));
      await provider.saveMeal(meal);
    }
    if (mounted && _tabIsActive) _confirmLogged(meal);
    return true;
  }

  /// The logged meal, or null when it was not logged.
  Future<MealModel?> _openProduct(
    FoodProduct product,
    String code, {
    String? photo,
  }) async {
    final provider = context.read<AppProvider>();
    final now = DateTime.now();
    final meal = product.toMeal(
      id: now.millisecondsSinceEpoch.toString(),
      timestamp: now,
      note: context.l10n.barcodeSourceNote(code),
      photoPaths: [?photo],
    );
    await Navigator.push(
      context,
      MaterialPageRoute<MealModel>(
        builder: (_) => MealDetailScreen(meal: meal, isNewEntry: true),
      ),
    );
    return provider.getMealById(meal.id);
  }

  /// Logs the product found in the picked photos, with all of them attached.
  /// Discarding it returns to the photos.
  Future<void> _openPhotoProduct(FoodProduct product) async {
    final provider = context.read<AppProvider>();
    final source = _photoBarcode.photo;
    final meal = product.toMeal(
      id: DateTime.now().millisecondsSinceEpoch.toString(),
      timestamp: _draft.mealTime,
      note: context.l10n.barcodeSourceNote(product.code),
      // The photo with the code shows the product; it comes first.
      photoPaths: [
        ?source,
        for (final photo in _draft.photos)
          if (photo != source) photo,
      ],
    );
    await Navigator.push(
      context,
      MaterialPageRoute<void>(
        builder: (_) => MealDetailScreen(meal: meal, isNewEntry: true),
      ),
    );
    final logged = provider.getMealById(meal.id);
    if (!mounted || logged == null) return;
    _startOver();
    _confirmLogged(logged);
  }

  /// No product or no nutrition values: the user may photograph the label.
  void _offerLabelPhoto(ProductLookupResult result, String code) {
    final l10n = context.l10n;
    final name = result.product?.displayName;
    AppToast.show(
      context,
      switch (result.status) {
        ProductLookupStatus.notFound => l10n.barcodeNotFound,
        ProductLookupStatus.failed => l10n.barcodeLookupFailed,
        _ => l10n.barcodeNoNutrition(name ?? code),
      },
      top: _messageTop,
      actionLabel: l10n.barcodeLabelAction,
      onAction: () {
        if (!mounted) return;
        Haptics.tick();
        _draft.note = l10n.barcodeLabelContext(name ?? 'EAN $code');
        _barcodes.labelCode = code;
      },
    );
  }

  /// Logs a meal without a photo: from a description, a product's name, or
  /// again from the list of meals eaten before.
  Future<void> _showQuickLog() async {
    if (_quickLogOpen || _isAnalyzing) return;
    final provider = context.read<AppProvider>();
    _quickLogOpen = true;
    final result = await showQuickLogSheet(
      context,
      recent: provider.recentDistinctMeals(),
      search: (query) =>
          _barcodes.lookup.search(query, language: provider.language),
    ).whenComplete(() => _quickLogOpen = false);
    if (result == null || !mounted) return;
    switch (result) {
      case QuickLogRepeat(:final meal):
        try {
          _confirmLogged(await provider.repeatMeal(meal));
        } catch (e) {
          if (!mounted) return;
          _showMessage(errorMessage(context.l10n, e), kind: AppToastKind.error);
        }
      case QuickLogDescribe(:final text):
        await _analyzeMeal(note: text);
      case QuickLogProduct(:final product):
        _confirmLogged(await _openProduct(product, product.code));
    }
  }

  // Messages -----------------------------------------------------------------

  /// Clear of the camera's top buttons, the gallery, shutter and tabs.
  double get _messageTop => MediaQuery.paddingOf(context).top + 76;

  void _showMessage(String message, {AppToastKind kind = AppToastKind.info}) {
    if (!mounted) return;
    AppToast.show(context, message, kind: kind, top: _messageTop);
  }

  /// Says what was logged, and takes it back. Null when it was not logged.
  void _confirmLogged(MealModel? meal) {
    if (!mounted || meal == null) return;
    final provider = context.read<AppProvider>();
    AppToast.show(
      context,
      context.l10n.quickLogLogged(meal.mealName),
      kind: AppToastKind.success,
      top: _messageTop,
      actionLabel: context.l10n.quickLogUndo,
      onAction: () => provider.deleteMeal(meal.id),
    );
  }

  int _logoTaps = 0;
  Timer? _logoTapTimer;

  /// Five quick taps on the logo show the numbers needed to diagnose a camera
  /// layout problem that cannot be reproduced elsewhere.
  void _onLogoTap() {
    _logoTaps++;
    _logoTapTimer?.cancel();
    _logoTapTimer = Timer(
      const Duration(milliseconds: 1500),
      () => _logoTaps = 0,
    );
    if (_logoTaps < 5) return;
    _logoTaps = 0;
    final media = MediaQuery.of(context);
    showCameraDiagnosticsDialog(context, [
      'app size ${media.size} dpr ${media.devicePixelRatio} '
          'padding ${media.padding}',
      'preview area $_previewSize',
      ..._camera.describe(),
      'tab active $_tabIsActive',
      browserCameraDiagnostics(),
    ]);
  }

  // Building -----------------------------------------------------------------

  @override
  bool get wantKeepAlive => true;

  @override
  Widget build(BuildContext context) {
    super.build(context);
    // A sheet or screen on top stops scanning: it rebuilds this screen when
    // it opens and closes.
    _routeIsCurrent = ModalRoute.of(context)?.isCurrent ?? true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _camera.sync();
      _barcodes.sync();
    });
    final isOnline = context.select<AppProvider, bool>((p) => p.isOnline);
    return Scaffold(
      backgroundColor: Colors.black,
      body: Stack(
        children: [
          Positioned.fill(
            child: _camera.permitted || _draft.isNotEmpty
                ? _buildContent()
                : CameraPermissionRequest(onGrant: _camera.start),
          ),
          if (!isOnline)
            Positioned(
              top: _messageTop,
              left: 0,
              right: 0,
              child: const IgnorePointer(child: Center(child: OfflineBanner())),
            ),
        ],
      ),
    );
  }

  Widget _buildContent() => Stack(
    children: [
      Positioned.fill(child: _buildCamera()),
      if (_isAnalyzing)
        Positioned.fill(
          child: AnalyzingView(heroImage: _analysisPhoto, tracker: _tracker),
        )
      else if (!_cameraShows)
        Positioned.fill(child: _buildReview())
      else if (_draft.isEmpty && _showCameraHint)
        Positioned(
          top: _messageTop,
          left: 16,
          right: 16,
          child: FirstUseCard(
            onDark: true,
            icon: Icons.photo_camera_outlined,
            title: context.l10n.hintCameraTitle,
            body: context.l10n.hintCameraBody,
            onDismiss: () {
              setState(() => _showCameraHint = false);
              FirstUseHints.markSeen(FirstUseHint.camera);
            },
          ),
        ),
    ],
  );

  Widget _buildReview() {
    // Leftovers are subtracted by the analysis, which has to run now.
    final canSubtractLeftovers = context.select<AppProvider, bool>(
      (p) => p.isOnline && p.apiKey.isNotEmpty,
    );
    // Two photos side by side: half the screen is enough.
    final width = (_screenWidth / 2).round();
    return PhotoReviewView(
      photos: _draft.photos,
      isAnalyzing: _isAnalyzing,
      imageFor: (photo) => _imageOf(photo, width: width),
      onOpen: _openPhoto,
      onRemove: (i) async => _removePhoto(_draft.photos[i]),
      onReorder: _draft.move,
      onDiscard: _discardPhotos,
      onAddPhoto: _takeMore,
      onAnalyze: _askAndAnalyze,
      hasLeftovers: _draft.hasLeftovers,
      onLeftoversChanged: canSubtractLeftovers ? _draft.setHasLeftovers : null,
      leftovers: _draft.leftovers,
      onAddLeftover: _addLeftover,
      onRemoveLeftover: _draft.removeLeftover,
      canAnalyze: _draft.canAnalyze,
      photoTakenAt: _draft.takenAt,
      usePhotoTime: _draft.usePhotoTime,
      onUsePhotoTimeChanged: (value) {
        Haptics.selection();
        _draft.setUsePhotoTime(value);
      },
    );
  }

  Widget _buildCamera() {
    final l10n = context.l10n;
    final controller = _camera.controller;
    final photos = _draft.photos;
    final veil = _camera.veil;
    // While the camera switches, the controls stay where they are.
    final showControls = controller != null || _camera.isSwitching;

    return Stack(
      children: [
        if (controller != null)
          Positioned.fill(
            child: CameraPreviewArea(
              key: ValueKey(_camera.startCount),
              session: _camera,
              controller: controller,
              pagingLock: widget.pagingLock,
              onLayout: (size) {
                _previewSize = size;
                _barcodes.setLayout(size, MediaQuery.paddingOf(context));
              },
            ),
          )
        else
          // Black while the camera starts, as the system camera does, in
          // either theme.
          Positioned.fill(child: _CameraPending(missing: _camera.hasNoCamera)),
        if (veil != null)
          Positioned.fill(
            child: CameraSwitchVeil(
              key: ObjectKey(veil.picture),
              snapshot: veil.picture,
              mirrored: veil.mirrored,
              fadeIn: veil.fadeIn,
              reveal: veil.reveal,
              onDone: () => _camera.removeVeil(veil.picture),
            ),
          ),
        if (showControls) ...[
          CameraLogo(onTap: _onLogoTap, backdrop: _barcodes.backdrop),
          CameraSwitchButton(
            enabled: _camera.canSwitch,
            onTap: _camera.switchCamera,
          ),
          CameraTorchButton(
            available: _camera.torchAvailable,
            isOn: _camera.torchOn,
            onTap: () => _camera.setTorch(!_camera.torchOn),
          ),
          if (!_isAnalyzing && _cameraShows)
            MealGuideOverlay(
              guideText: _barcodes.labelCode != null
                  ? l10n.barcodeLabelGuide
                  : l10n.cameraGuideText,
              lock: photos.isEmpty ? _barcodes.lock : null,
            ),
        ],
        if (photos.isNotEmpty) BackToSelectionButton(onTap: _backToReview),
        CameraBottomBar(
          photoCount: photos.length,
          lastPhoto: photos.isEmpty ? null : _imageOf(photos.last, width: 180),
          isCapturing: _isCapturing,
          onGallery: _pickFromGallery,
          onCapture: _capturePhoto,
          onReview: _backToReview,
          onQuickLog: _showQuickLog,
        ),
      ],
    );
  }
}

/// Instead of the preview: the camera is starting, or there is none.
class _CameraPending extends StatelessWidget {
  final bool missing;
  const _CameraPending({required this.missing});

  @override
  Widget build(BuildContext context) => ColoredBox(
    color: Colors.black,
    child: Center(
      child: missing
          ? Padding(
              padding: const EdgeInsets.all(32),
              child: Text(
                '${context.l10n.cameraNotAvailableWeb}\n'
                '${context.l10n.useGalleryInstead}',
                textAlign: TextAlign.center,
                style: AppTypography.bodyMedium.copyWith(color: Colors.white),
              ),
            )
          : const SizedBox(
              width: 24,
              height: 24,
              child: CircularProgressIndicator(
                strokeWidth: 2,
                color: Colors.white54,
              ),
            ),
    ),
  );
}
