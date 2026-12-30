import 'dart:async';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../app/auth_state.dart';
import '../../app/main_tab_controller.dart';
import '../auth/login_screen.dart';
import '../call_analysis/call_analysis_channel.dart';
import '../call_analysis/call_analysis_screen.dart';
import '../report/report_screen.dart';
import '../shared/guest_menu.dart';
import '../shared/scamshield_navigation.dart';
import '../sms_analysis/sms_analysis_channel.dart';
import '../sms_analysis/sms_analysis_screen.dart';
import 'home_intro.dart';
import 'scam_check_card.dart';
import 'scam_check_web_theme.dart';

class HomeScreen extends StatefulWidget {
  const HomeScreen({super.key, this.onSignOut, this.onLightModeChanged});

  final VoidCallback? onSignOut;
  final ValueChanged<bool>? onLightModeChanged;

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> {
  static const List<ScamShieldTab> _shellTabs = [
    ScamShieldTab.report,
    ScamShieldTab.smsAnalysis,
    ScamShieldTab.check,
    ScamShieldTab.callAnalysis,
  ];

  static int _indexForTab(ScamShieldTab tab) {
    final index = _shellTabs.indexOf(tab);
    return index < 0 ? _shellTabs.indexOf(ScamShieldTab.check) : index;
  }

  MainTabController? _ownedTabController;
  MainTabController? _activeTabController;
  late final PageController _pageController;
  final _reportKey = GlobalKey<ReportScreenState>();
  var _followUpSelectedTab = ScamShieldTab.check;
  ScamShieldTab _lastRenderedTab = ScamShieldTab.check;
  bool _hasSession = false;
  bool _syncingPageController = false;
  bool _confirmingSwipeLeave = false;
  bool _userDraggingPage = false;

  @override
  void initState() {
    super.initState();
    _pageController = PageController(
      initialPage: _indexForTab(ScamShieldTab.check),
    );
    _pageController.addListener(_onPageScroll);
  }

  MainTabController _resolveTabController(BuildContext context) {
    final provided = context.watch<MainTabController?>();
    if (provided != null) {
      _activeTabController = provided;
      return provided;
    }
    final owned = _ownedTabController ??= MainTabController();
    _activeTabController = owned;
    return owned;
  }

  @override
  void dispose() {
    _pageController.removeListener(_onPageScroll);
    _pageController.dispose();
    _ownedTabController?.dispose();
    super.dispose();
  }

  void _onPageScroll() {
    if (!_hasSession || _syncingPageController || !_pageController.hasClients) {
      return;
    }
    final page = _pageController.page;
    final controller = _activeTabController;
    if (page == null || controller == null) return;

    final currentIdx = _indexForTab(controller.currentTab);
    final delta = page - currentIdx;
    if (delta.abs() < 0.05) return;

    final neighborIdx = delta > 0
        ? (currentIdx + 1).clamp(0, _shellTabs.length - 1)
        : (currentIdx - 1).clamp(0, _shellTabs.length - 1);
    final neighborTab = _shellTabs[neighborIdx];
    if (!controller.isTabMounted(neighborTab)) {
      controller.mountTab(neighborTab);
    }
  }

  void _syncPageToIndex(int targetIndex) {
    if (!_pageController.hasClients) return;
    final currentPage = _pageController.page?.round();
    if (currentPage == targetIndex) return;
    _syncingPageController = true;
    try {
      _pageController.jumpToPage(targetIndex);
    } finally {
      _syncingPageController = false;
    }
  }

  Future<void> _onPageChanged(int index) async {
    if (_syncingPageController || !_hasSession) return;
    final controller = _activeTabController;
    if (controller == null) return;
    if (!_userDraggingPage) {
      _syncPageToIndex(_indexForTab(controller.currentTab));
      return;
    }
    final targetTab = _shellTabs[index];
    if (targetTab == controller.currentTab) return;

    if (controller.currentTab == ScamShieldTab.report &&
        (_reportKey.currentState?.hasDraft ?? false)) {
      if (_confirmingSwipeLeave) return;
      _confirmingSwipeLeave = true;
      try {
        final allowed = await _confirmLeaveReportTab(controller);
        if (!mounted) return;
        if (!allowed) {
          _syncingPageController = true;
          try {
            await _pageController.animateToPage(
              _indexForTab(ScamShieldTab.report),
              duration: const Duration(milliseconds: 220),
              curve: Curves.easeOutCubic,
            );
          } finally {
            _syncingPageController = false;
          }
          return;
        }
      } finally {
        _confirmingSwipeLeave = false;
      }
    }

    controller.selectTab(targetTab);
  }

  void _dismissKeyboard() {
    FocusManager.instance.primaryFocus?.unfocus();
  }

  void _openLogin(BuildContext context) {
    _dismissKeyboard();
    Navigator.of(
      context,
    ).push<bool>(MaterialPageRoute(builder: (_) => const LoginScreen()));
  }

  Future<void> _handleSignOut(BuildContext context, AuthState authState) async {
    await authState.signOut();
    if (!context.mounted) {
      return;
    }
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(const SnackBar(content: Text('Đã đăng xuất.')));
  }

  Future<bool> _confirmLeaveReportTab(MainTabController tabController) async {
    final state = _reportKey.currentState;
    if (state == null || !state.hasDraft) {
      return true;
    }
    final discard = await state.confirmTabChange();
    if (discard) {
      tabController.discardReportTab();
    }
    return discard;
  }

  Future<void> _handleBackTab(MainTabController tabController) async {
    if (!tabController.canPopTab) return;
    if (tabController.currentTab == ScamShieldTab.report) {
      final allowed = await _confirmLeaveReportTab(tabController);
      if (!allowed || !mounted) return;
    }
    tabController.popTab();
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final authState = context.watch<AuthState?>();
    final tabController = _resolveTabController(context);
    final user = authState?.user;
    final accessToken = authState?.session?.accessToken;
    final hasSession = accessToken != null && accessToken.isNotEmpty;
    _hasSession = hasSession;
    final VoidCallback? effectiveSignOut =
        widget.onSignOut ??
        (authState != null && authState.isAuthenticated
            ? () => _handleSignOut(context, authState)
            : null);

    final activeTab =
        (tabController.currentTab == ScamShieldTab.check || hasSession)
        ? tabController.currentTab
        : ScamShieldTab.check;
    final enteredReportTab =
        activeTab == ScamShieldTab.report &&
        _lastRenderedTab != ScamShieldTab.report &&
        _reportKey.currentState != null;
    final leftCheckTab =
        _lastRenderedTab == ScamShieldTab.check &&
        activeTab != ScamShieldTab.check;
    _lastRenderedTab = activeTab;
    if (enteredReportTab) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) {
          _reportKey.currentState?.refreshCategories();
        }
      });
    }
    if (leftCheckTab) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) {
          _dismissKeyboard();
        }
      });
    }
    final resolvedIndex = _indexForTab(activeTab);
    if (_pageController.hasClients &&
        _pageController.page?.round() != resolvedIndex &&
        !_confirmingSwipeLeave) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && !_confirmingSwipeLeave) {
          _syncPageToIndex(resolvedIndex);
        }
      });
    }

    final selectedNavTab = activeTab == ScamShieldTab.check
        ? _followUpSelectedTab
        : activeTab;
    final scaffoldBg = activeTab == ScamShieldTab.check
        ? ScamCheckWebTheme.canvasBg(isDark)
        : Theme.of(context).scaffoldBackgroundColor;

    final checkTabBody = SafeArea(
      bottom: false,
      child: ScamCheckCard(
        accessToken: accessToken,
        deferQuotaLoad: authState?.isInitializing ?? false,
        onOpenLogin: () => _openLogin(context),
        onFollowUpTabChanged: (tab) =>
            setState(() => _followUpSelectedTab = tab),
        idleHeader: const HomeIntro(),
      ),
    );

    final canPopRoute = !hasSession || !tabController.canPopTab;
    return PopScope(
      canPop: canPopRoute,
      onPopInvokedWithResult: (didPop, _) {
        if (didPop || canPopRoute) return;
        unawaited(_handleBackTab(tabController));
      },
      child: Scaffold(
        backgroundColor: scaffoldBg,
        onEndDrawerChanged: (isOpened) {
          if (isOpened && activeTab == ScamShieldTab.check) {
            _dismissKeyboard();
          }
        },
        endDrawer: GuestMenu(
          user: user,
          onLogin: () => _openLogin(context),
          onSignOut: effectiveSignOut,
          onLightModeChanged: widget.onLightModeChanged,
        ),
        body: !hasSession
            ? checkTabBody
            : NotificationListener<ScrollNotification>(
                onNotification: (notification) {
                  if (notification.depth != 0) return false;
                  if (notification is ScrollStartNotification) {
                    _userDraggingPage = notification.dragDetails != null;
                    if (_userDraggingPage && activeTab == ScamShieldTab.check) {
                      _dismissKeyboard();
                    }
                  } else if (notification is ScrollEndNotification) {
                    _userDraggingPage = false;
                  }
                  return false;
                },
                child: PageView(
                  controller: _pageController,
                  physics: const PageScrollPhysics(),
                  onPageChanged: (index) => unawaited(_onPageChanged(index)),
                  children: [
                    _KeepAliveTabSlot(
                      child: tabController.isTabMounted(ScamShieldTab.report)
                          ? KeyedSubtree(
                              key: ValueKey<int>(
                                tabController.reportResetEpoch,
                              ),
                              child: ReportScreen(
                                key: _reportKey,
                                accessToken: accessToken,
                                onSignOut: effectiveSignOut,
                                onLightModeChanged: widget.onLightModeChanged,
                                embeddedInShell: true,
                              ),
                            )
                          : const SizedBox.shrink(),
                    ),
                    _KeepAliveTabSlot(
                      child:
                          tabController.isTabMounted(ScamShieldTab.smsAnalysis)
                          ? SmsAnalysisScreen(
                              accessToken: accessToken,
                              gateway:
                                  context.read<SmsAnalysisGateway?>() ??
                                  const MethodChannelSmsAnalysisGateway(),
                              onSignOut: effectiveSignOut,
                              onLightModeChanged: widget.onLightModeChanged,
                              embeddedInShell: true,
                            )
                          : const SizedBox.shrink(),
                    ),
                    _KeepAliveTabSlot(child: checkTabBody),
                    _KeepAliveTabSlot(
                      child:
                          tabController.isTabMounted(ScamShieldTab.callAnalysis)
                          ? CallAnalysisScreen(
                              accessToken: accessToken,
                              gateway:
                                  context.read<CallAnalysisGateway?>() ??
                                  const MethodChannelCallAnalysisGateway(),
                              onSignOut: effectiveSignOut,
                              onLightModeChanged: widget.onLightModeChanged,
                              embeddedInShell: true,
                            )
                          : const SizedBox.shrink(),
                    ),
                  ],
                ),
              ),
        bottomNavigationBar: ScamShieldNavigation(
          selected: selectedNavTab,
          onSignOut: effectiveSignOut,
          onLightModeChanged: widget.onLightModeChanged,
          confirmTabChange: activeTab == ScamShieldTab.report
              ? () => _confirmLeaveReportTab(tabController)
              : null,
        ),
      ),
    );
  }
}

class _KeepAliveTabSlot extends StatefulWidget {
  const _KeepAliveTabSlot({required this.child});

  final Widget child;

  @override
  State<_KeepAliveTabSlot> createState() => _KeepAliveTabSlotState();
}

class _KeepAliveTabSlotState extends State<_KeepAliveTabSlot>
    with AutomaticKeepAliveClientMixin {
  @override
  bool get wantKeepAlive => true;

  @override
  Widget build(BuildContext context) {
    super.build(context);
    return widget.child;
  }
}
