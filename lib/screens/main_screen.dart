import 'dart:async';

import 'package:provider/provider.dart';
import '../providers/app_provider.dart';
import 'package:flutter/material.dart';
import '../l10n/app_localizations.dart';
import '../extensions/l10n_extension.dart';
import '../services/icon_menu.dart';
import '../theme/app_colors.dart';
import 'add_weight_screen.dart';
import 'home_screen.dart';
import 'progress_screen.dart';
import 'today_screen.dart';
import '../widgets/floating_tab_bar.dart';
import '../utils/haptics.dart';
import '../widgets/app_toast.dart';
import '../widgets/common/quiet_while_hidden.dart';
import '../widgets/common/warm_up.dart';
import 'home/analyzing_view.dart';
import 'home/meal_context_sheet.dart';
import 'home/quick_log_sheet.dart';
import 'meal_detail/components_section.dart';
import 'meal_detail/retry_sheet.dart';

class MainScreen extends StatefulWidget {
  const MainScreen({super.key});

  @override
  State<MainScreen> createState() => _MainScreenState();
}

class _MainScreenState extends State<MainScreen> with WidgetsBindingObserver {
  bool _updateToastShown = false;
  // True while a tab tap drives the page animation, so the haptic for a swipe
  // is not repeated and the tab bar does not flicker through the pages in between.
  bool _navigating = false;
  // Set by the camera while two fingers pinch, so a pinch never pages.
  final ValueNotifier<bool> _pagingLocked = ValueNotifier(false);
  final ValueNotifier<bool> _cameraShown = ValueNotifier(true);

  int _currentIndex = 1; // Opens on the camera, in the middle
  late final PageController _pageController;
  late final ValueNotifier<bool> _cameraTabActive;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _pageController = PageController(initialPage: _currentIndex);
    _cameraTabActive = ValueNotifier(_currentIndex == 1);
    _pageController.addListener(_followSwipe);
    WidgetsBinding.instance.addPostFrameCallback((_) => _warmUp());
  }

  // Off until the app has started: then the pages beside the shown one are
  // built ahead, so the first swipe to them does not stall.
  bool _buildNeighbours = false;
  Timer? _neighbourTimer;

  /// Once the app is up and at rest, draws the sheets and views that open on
  /// a tap once, out of sight, and then builds the other tabs, so none of
  /// them stalls the first time it opens. One per frame, with pauses, so the
  /// start stays as fast as before.
  Future<void> _warmUp() async {
    _neighbourTimer = Timer(const Duration(milliseconds: 120), () {
      if (mounted && !_buildNeighbours) {
        setState(() => _buildNeighbours = true);
      }
    });
    await WarmUp.run([
      mealContextSheetWarmUp,
      analyzingViewWarmUp,
      retrySheetWarmUp,
      componentSheetWarmUp,
      quickLogSheetWarmUp,
    ]);
  }

  /// While a finger drags the pages, the camera runs whenever any of it is
  /// on screen: it keeps playing while it slides out and plays again as soon
  /// as it slides back in, instead of switching at the halfway point.
  void _followSwipe() {
    if (_navigating || !_pageController.hasClients) return;
    final page = _pageController.page;
    if (page == null) return;
    _cameraTabActive.value = (page - 1).abs() < 0.995;
  }

  @override
  void dispose() {
    _neighbourTimer?.cancel();
    WidgetsBinding.instance.removeObserver(this);
    _pageController.dispose();
    _cameraTabActive.dispose();
    _pagingLocked.dispose();
    _cameraShown.dispose();
    _quickLogRequest.dispose();
    _dayRequest.dispose();
    _todayTabActive.dispose();
    _todayReselected.dispose();
    _progressReselected.dispose();
    super.dispose();
  }

  /// A day the Progress tab asked the Today tab to show.
  final ValueNotifier<DateTime?> _dayRequest = ValueNotifier(null);
  late final ValueNotifier<bool> _todayTabActive = ValueNotifier(
    _currentIndex == 0,
  );

  // Bumped when the shown tab is tapped again: it scrolls back to its top.
  final ValueNotifier<int> _todayReselected = ValueNotifier(0);
  final ValueNotifier<int> _progressReselected = ValueNotifier(0);

  late final List<Widget> _screens = [
    TodayScreen(
      key: const ValueKey('today'),
      activeListenable: _todayTabActive,
      dayRequest: _dayRequest,
      reselected: _todayReselected,
      onOpenCamera: () => _goTo(1),
    ),
    HomeScreen(
      key: const ValueKey('home'),
      activeListenable: _cameraTabActive,
      pagingLock: _pagingLocked,
      cameraShown: _cameraShown,
      quickLogRequest: _quickLogRequest,
    ),
    ProgressScreen(
      key: const ValueKey('progress'),
      reselected: _progressReselected,
      onOpenDay: (day) {
        _dayRequest.value = day;
        _goTo(0);
      },
    ),
  ];

  void _setActive(int index) {
    _cameraTabActive.value = index == 1;
    _todayTabActive.value = index == 0;
  }

  void _goTo(int index) {
    final from = _currentIndex;
    // The camera starts only once its page has settled: starting it during
    // the slide costs frames. Leaving it stops it at once.
    if (index == 1) {
      _todayTabActive.value = false;
    } else {
      _setActive(index);
    }
    setState(() => _currentIndex = index);
    // Today and Progress sit either side of the camera; sliding between them
    // would drag the live camera through the screen, so that tap switches
    // in place, like a tab bar does.
    if ((index - from).abs() > 1) {
      _navigating = true;
      _pageController.jumpToPage(index);
      _navigating = false;
      return;
    }
    _navigating = true;
    _pageController
        .animateToPage(
          index,
          duration: const Duration(milliseconds: 320),
          curve: Curves.easeOutCubic,
        )
        .whenComplete(() {
          _navigating = false;
          if (mounted && _currentIndex == index) _setActive(index);
        });
  }

  final ValueNotifier<int> _quickLogRequest = ValueNotifier(0);

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final l10n = context.l10n;
    IconMenu.show(
      quickLog: l10n.quickLogTitle,
      logWeight: l10n.logWeight,
      onChosen: _onIconMenu,
    );
  }

  void _onIconMenu(IconMenuAction action) {
    if (!mounted) return;
    switch (action) {
      case IconMenuAction.quickLog:
        if (_currentIndex != 1) _goTo(1);
        _quickLogRequest.value++;
      case IconMenuAction.logWeight:
        Navigator.of(context).push(
          MaterialPageRoute<void>(builder: (_) => const AddWeightScreen()),
        );
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      context.read<AppProvider>().refreshReminderTimezone();
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;

    // Back on Today or Progress returns to the camera, where the app opens,
    // as Android apps do with their tabs; back on the camera leaves the app.
    // It never goes back to the onboarding.
    return PopScope(
      canPop: _currentIndex == 1,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _goTo(1);
      },
      child: _buildBody(l10n),
    );
  }

  Widget _buildBody(AppLocalizations l10n) {
    final (hideNavigation, updateAvailable) = context.select(
      (AppProvider p) => (p.isMealAnalysisActive, p.updateAvailable),
    );

    // Offer the update once, as a toast that moves nothing; Settings keeps a
    // permanent Reload row until the app is updated.
    if (updateAvailable && !_updateToastShown) {
      _updateToastShown = true;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        AppToast.show(
          context,
          l10n.updateReady,
          actionLabel: l10n.reloadButton,
          onAction: context.read<AppProvider>().performUpdate,
          duration: const Duration(seconds: 10),
          // Above the tab bar, clear of every tab's content at the top.
          bottom:
              MediaQuery.paddingOf(context).bottom + FloatingTabBar.height + 20,
        );
      });
    }

    final media = MediaQuery.of(context);
    // The tab bar floats over the pages; the pages keep their content clear
    // of it through the bottom padding.
    final barSpace = hideNavigation ? 0.0 : FloatingTabBar.height + 12;
    return Scaffold(
      backgroundColor: AppColors.canvas,
      body: Stack(
        children: [
          Positioned.fill(
            child: MediaQuery(
              data: media.copyWith(
                padding: media.padding.copyWith(
                  bottom: media.padding.bottom + barSpace,
                ),
              ),
              // The page follows the finger, rubber-bands at the ends and
              // settles with the platform's scroll physics.
              child: ValueListenableBuilder<bool>(
                valueListenable: _pagingLocked,
                builder: (context, locked, _) => PageView(
                  controller: _pageController,
                  allowImplicitScrolling: _buildNeighbours,
                  physics: locked ? const NeverScrollableScrollPhysics() : null,
                  onPageChanged: (index) {
                    // A message about one tab does not stay over another.
                    AppToast.dismiss();
                    // A tab tap already set the target page.
                    if (_navigating) return;
                    // The camera follows the page position (_followSwipe).
                    _todayTabActive.value = index == 0;
                    Haptics.selection();
                    setState(() => _currentIndex = index);
                  },
                  children: [
                    for (var i = 0; i < _screens.length; i++)
                      _VisibleTickers(
                        controller: _pageController,
                        index: i,
                        child: QuietWhileHidden<AppProvider>(
                          child: _screens[i],
                        ),
                      ),
                  ],
                ),
              ),
            ),
          ),
          // The page fades out below the bar instead of peeking out from it.
          if (!hideNavigation && _currentIndex != 1)
            Positioned(
              left: 0,
              right: 0,
              bottom: 0,
              height: media.padding.bottom + 8 + FloatingTabBar.height,
              child: IgnorePointer(
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    gradient: LinearGradient(
                      begin: Alignment.topCenter,
                      end: Alignment.bottomCenter,
                      stops: const [0, 0.7],
                      colors: [
                        AppColors.canvas.withValues(alpha: 0),
                        AppColors.canvas,
                      ],
                    ),
                  ),
                ),
              ),
            ),
          if (!hideNavigation)
            Positioned(
              left: 16,
              right: 16,
              bottom: media.padding.bottom + 8,
              child: ValueListenableBuilder<bool>(
                valueListenable: _cameraShown,
                builder: (context, cameraShown, _) => FloatingTabBar(
                  currentIndex: _currentIndex,
                  onCamera: _currentIndex == 1 && cameraShown,
                  labels: [l10n.today, l10n.tabCamera, l10n.tabProgress],
                  onTap: (index) {
                    Haptics.tick();
                    if (index != _currentIndex) {
                      _goTo(index);
                    } else if (index == 0) {
                      _todayReselected.value++;
                    } else if (index == 2) {
                      _progressReselected.value++;
                    }
                  },
                ),
              ),
            ),
        ],
      ),
    );
  }
}

/// Runs the animations of a tab only while some of it is on screen. A
/// spinner on a hidden tab (a meal being analysed on Today) otherwise drew
/// frames the whole time behind the shown one: the camera lagged for as
/// long as an analysis ran.
class _VisibleTickers extends StatelessWidget {
  final PageController controller;
  final int index;
  final Widget child;

  const _VisibleTickers({
    required this.controller,
    required this.index,
    required this.child,
  });

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: controller,
      builder: (context, child) {
        final position = controller.hasClients ? controller.position : null;
        final page = position != null && position.haveDimensions
            ? controller.page!
            : controller.initialPage.toDouble();
        return TickerMode(enabled: (page - index).abs() < 1, child: child!);
      },
      child: child,
    );
  }
}
