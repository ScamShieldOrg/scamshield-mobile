import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:provider/provider.dart';

import '../../app/android_permissions.dart';
import '../../core/config/api_config.dart';
import '../../core/theme/app_theme.dart';
import '../shared/guest_menu.dart';
import '../shared/scamshield_navigation.dart';
import '../shared/tab_content_reveal.dart';
import '../shared/tab_skeleton.dart';
import 'add_watched_sms_sender_sheet.dart';
import 'sms_analysis_channel.dart';
import 'sms_analysis_models.dart';
import 'sms_sender_thread_screen.dart';
import 'sms_status_badge.dart';
import 'sms_watcher_settings_sheet.dart';

enum _SmsChannelTab { sms, otherApps }

enum _SmsTabIndicator { none, analyzing, newSafe, newScam }

class SmsAnalysisScreen extends StatefulWidget {
  const SmsAnalysisScreen({
    super.key,
    this.accessToken,
    this.onSignOut,
    this.onLightModeChanged,
    this.gateway = const MethodChannelSmsAnalysisGateway(),
    this.permissionGateway,
  });

  final String? accessToken;
  final VoidCallback? onSignOut;
  final ValueChanged<bool>? onLightModeChanged;
  final SmsAnalysisGateway gateway;
  final AndroidPermissionGateway? permissionGateway;

  @visibleForTesting
  static void resetTabSeenStateForTest() {
    _SmsAnalysisScreenState._lastSeenTimestampByTab.clear();
  }

  @override
  State<SmsAnalysisScreen> createState() => _SmsAnalysisScreenState();
}

class _SmsAnalysisScreenState extends State<SmsAnalysisScreen>
    with WidgetsBindingObserver {
  static final Map<_SmsChannelTab, int> _lastSeenTimestampByTab = {};

  final _searchController = TextEditingController();

  late AndroidPermissionController _permissionController;
  AndroidPermissionController? _ownedPermissionController;
  bool _didAutoRequestOnEntry = false;
  bool _didAutoOpenAddSheet = false;
  bool _addSheetOpen = false;

  SmsAnalysisSnapshot? _snapshot;
  _SmsChannelTab _activeTab = _SmsChannelTab.sms;
  String _searchQuery = '';
  bool _loading = true;
  bool _fabExtended = true;

  StreamSubscription<String>? _eventSub;
  Timer? _analyzingPollTimer;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _attachPermissionController();

    String? configuredApiBase;
    try {
      configuredApiBase = ApiConfig.baseUrl;
    } catch (_) {}
    if (widget.accessToken != null && widget.accessToken!.isNotEmpty) {
      widget.gateway.setAuthToken(
        widget.accessToken,
        apiBaseUrl: configuredApiBase,
      );
    }

    _refresh();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) {
        _autoRequestPermissionsOnEntry();
      }
    });
    _eventSub = widget.gateway.events.listen((event) {
      if (event == 'records_changed') {
        _refresh(showLoader: false);
      }
    });
  }

  void _attachPermissionController() {
    if (widget.permissionGateway != null) {
      _ownedPermissionController = AndroidPermissionController(
        gateway: widget.permissionGateway!,
      );
      _permissionController = _ownedPermissionController!;
    } else {
      final provided = context.read<AndroidPermissionController?>();
      if (provided != null) {
        _permissionController = provided;
      } else {
        _ownedPermissionController = AndroidPermissionController();
        _permissionController = _ownedPermissionController!;
      }
    }
    _permissionController.addListener(_onPermissionChanged);
  }

  void _onPermissionChanged() {
    if (mounted) {
      setState(() {});
    }
  }

  Future<void> _autoRequestPermissionsOnEntry() async {
    if (_didAutoRequestOnEntry) return;
    _didAutoRequestOnEntry = true;
    await _permissionController.ensureSmsTabPermissions();
    if (!mounted) return;
    await _refresh(showLoader: false);
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      _permissionController.refresh();
      _refresh(showLoader: false);
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _permissionController.removeListener(_onPermissionChanged);
    _ownedPermissionController?.dispose();
    _eventSub?.cancel();
    _analyzingPollTimer?.cancel();
    _searchController.dispose();
    super.dispose();
  }

  void _syncAnalyzingTimer() {
    _analyzingPollTimer?.cancel();
    if (_snapshot?.hasAnalyzingMessages ?? false) {
      _analyzingPollTimer = Timer.periodic(
        const Duration(seconds: 2),
        (_) => _refresh(showLoader: false),
      );
    }
  }

  Future<void> _refresh({bool showLoader = false}) async {
    if (showLoader && mounted) {
      setState(() => _loading = true);
    }
    try {
      final snapshot = await widget.gateway.getStatus();
      if (!mounted) return;
      _updateTabSeenOnSnapshot(snapshot);
      setState(() {
        _snapshot = snapshot;
        _loading = false;
      });
      _syncAnalyzingTimer();
      _maybeAutoOpenAddSheet();
    } catch (_) {
      if (mounted) {
        setState(() => _loading = false);
      }
    }
  }

  List<WatchedSmsSenderSummary> _sendersForTab(
    _SmsChannelTab tab, {
    SmsAnalysisSnapshot? snapshot,
  }) {
    final source = snapshot ?? _snapshot;
    final senders = source?.watchedSenders ?? const <WatchedSmsSenderSummary>[];
    return senders
        .where(
          (sender) =>
              tab == _SmsChannelTab.sms ? !sender.isZalo : sender.isZalo,
        )
        .toList(growable: false);
  }

  int _maxTimestampForTab(_SmsChannelTab tab, SmsAnalysisSnapshot snapshot) {
    var maxTs = 0;
    for (final sender in _sendersForTab(tab, snapshot: snapshot)) {
      if (sender.latestReceivedAtMs > maxTs) {
        maxTs = sender.latestReceivedAtMs;
      }
    }
    return maxTs;
  }

  void _updateTabSeenOnSnapshot(SmsAnalysisSnapshot snapshot) {
    for (final tab in _SmsChannelTab.values) {
      final maxTs = _maxTimestampForTab(tab, snapshot);
      if (tab == _activeTab || !_lastSeenTimestampByTab.containsKey(tab)) {
        _lastSeenTimestampByTab[tab] = maxTs;
      }
    }
  }

  _SmsTabIndicator _indicatorForTab(_SmsChannelTab tab) {
    if (tab == _activeTab) return _SmsTabIndicator.none;
    final tabSenders = _sendersForTab(tab);
    if (tabSenders.any(
      (sender) =>
          sender.hasAnalyzing || sender.latestBadge == SmsUiBadge.analyzing,
    )) {
      return _SmsTabIndicator.analyzing;
    }
    final lastSeen = _lastSeenTimestampByTab[tab] ?? 0;
    final unseen = tabSenders
        .where((sender) => sender.latestReceivedAtMs > lastSeen)
        .toList(growable: false);
    if (unseen.isEmpty) return _SmsTabIndicator.none;
    if (unseen.any((sender) => sender.latestBadge == SmsUiBadge.scamRisk)) {
      return _SmsTabIndicator.newScam;
    }
    return _SmsTabIndicator.newSafe;
  }

  void _maybeAutoOpenAddSheet() {
    final current = _snapshot;
    if (_activeTab != _SmsChannelTab.sms ||
        current == null ||
        current.watchedSenders.isNotEmpty ||
        _didAutoOpenAddSheet ||
        _addSheetOpen ||
        !mounted) {
      return;
    }
    _didAutoOpenAddSheet = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || _addSheetOpen || _activeTab != _SmsChannelTab.sms) return;
      if (_snapshot?.watchedSenders.isNotEmpty ?? false) return;
      _openAddWatchedSenderSheet();
    });
  }

  Future<void> _openAddWatchedSenderSheet() async {
    if (_addSheetOpen) return;
    final current = _snapshot ?? const SmsAnalysisSnapshot.empty();
    _addSheetOpen = true;
    try {
      await showAddWatchedSmsSenderSheet(
        context,
        initialSnapshot: current,
        gateway: widget.gateway,
        permissionController: _permissionController,
        onChanged: () => _refresh(showLoader: false),
      );
    } finally {
      _addSheetOpen = false;
    }
  }

  void _openSettingsSheet() {
    final current = _snapshot ?? const SmsAnalysisSnapshot.empty();
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (_) => SmsWatcherSettingsSheet(
        initialSnapshot: current,
        permissionController: _permissionController,
        gateway: widget.gateway,
        onChanged: () => _refresh(showLoader: false),
      ),
    );
  }

  Future<void> _openSenderThread(WatchedSmsSenderSummary sender) async {
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => SmsSenderThreadScreen(
          sender: sender,
          gateway: widget.gateway,
          accessToken: widget.accessToken,
          onSignOut: widget.onSignOut,
          onLightModeChanged: widget.onLightModeChanged,
        ),
      ),
    );
    if (mounted) {
      await _refresh(showLoader: false);
    }
  }

  Future<bool> _confirmAndRemoveSender(WatchedSmsSenderSummary sender) async {
    final isZalo = sender.isZalo;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) {
        final colors = Theme.of(dialogContext).colorScheme;
        return AlertDialog(
          title: Text(
            isZalo ? 'Xóa lịch sử Zalo này?' : 'Bỏ theo dõi đầu số này?',
          ),
          content: Text(
            isZalo
                ? 'Nếu đang đồng bộ tin nhắn, kết quả cũng sẽ bị xóa trên cloud và các thiết bị khác. Xóa lịch sử Zalo từ ${sender.displaySender}.'
                : 'ScamShield sẽ dừng tự động phân tích tin nhắn mới và giữ lịch sử phân tích của ${sender.displaySender}.',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(dialogContext).pop(false),
              child: const Text('Hủy'),
            ),
            FilledButton(
              style: FilledButton.styleFrom(
                backgroundColor: colors.error,
                foregroundColor: colors.onError,
              ),
              onPressed: () => Navigator.of(dialogContext).pop(true),
              child: Text(isZalo ? 'Xóa' : 'Bỏ theo dõi'),
            ),
          ],
        );
      },
    );
    if (confirmed != true || !mounted) return false;
    final removed = await widget.gateway.removeWatchedSender(
      sender.canonicalSender,
    );
    if (!mounted) return false;
    if (removed) {
      await _refresh(showLoader: false);
      if (!mounted) return true;
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(
          SnackBar(
            content: Text(
              isZalo
                  ? 'Đã xóa lịch sử Zalo từ ${sender.displaySender}.'
                  : 'Đã bỏ theo dõi ${sender.displaySender}.',
            ),
          ),
        );
    }
    return removed && isZalo;
  }

  List<WatchedSmsSenderSummary> get _channelSenders {
    final senders =
        _snapshot?.watchedSenders ?? const <WatchedSmsSenderSummary>[];
    return senders
        .where(
          (sender) =>
              _activeTab == _SmsChannelTab.sms ? !sender.isZalo : sender.isZalo,
        )
        .toList(growable: false);
  }

  List<WatchedSmsSenderSummary> get _filteredSenders {
    return _channelSenders
        .where((sender) => sender.matchesSearch(_searchQuery))
        .toList(growable: false);
  }

  List<String> _missingPermissionLabels() {
    final permSnapshot = _permissionController.snapshot;
    if (permSnapshot != null && permSnapshot.supported) {
      return permSnapshot.missingMandatoryLabels;
    }
    final snapshot = _snapshot;
    if (snapshot == null || snapshot.hasRequiredSmsPermissions) {
      return const [];
    }
    return [
      if (!snapshot.smsPermissionGranted) 'Tin nhắn SMS',
      if (!snapshot.notificationPermissionGranted) 'Thông báo',
    ];
  }

  bool _handleListScrollNotification(ScrollNotification notification) {
    if (notification.metrics.axis != Axis.vertical) return false;
    if (notification is UserScrollNotification) {
      if (notification.direction == ScrollDirection.reverse &&
          notification.metrics.maxScrollExtent > 0 &&
          _fabExtended) {
        setState(() => _fabExtended = false);
      } else if (notification.direction == ScrollDirection.forward &&
          !_fabExtended) {
        setState(() => _fabExtended = true);
      }
    } else if (notification is ScrollUpdateNotification &&
        notification.metrics.pixels <= 8 &&
        !_fabExtended) {
      setState(() => _fabExtended = true);
    }
    return false;
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final isDark = theme.brightness == Brightness.dark;
    final senders = _filteredSenders;
    final missingLabels = _missingPermissionLabels();
    final hasPermanentlyDenied =
        _permissionController.snapshot?.hasMandatoryPermanentlyDenied ?? false;

    return Scaffold(
      endDrawer: GuestMenu(
        onSignOut: widget.onSignOut,
        onLightModeChanged: widget.onLightModeChanged,
      ),
      bottomNavigationBar: ScamShieldNavigation(
        selected: ScamShieldTab.smsAnalysis,
        onSignOut: widget.onSignOut,
        onLightModeChanged: widget.onLightModeChanged,
      ),
      floatingActionButton: _activeTab == _SmsChannelTab.sms
          ? FloatingActionButton.extended(
              key: const Key('sms_add_watched_fab'),
              isExtended: _fabExtended,
              onPressed: _openAddWatchedSenderSheet,
              tooltip: 'Chọn đầu số SMS để theo dõi',
              backgroundColor: isDark
                  ? const Color(0xFF223859)
                  : const Color(0xFFDCEBFF),
              foregroundColor: isDark
                  ? const Color(0xFF9ACCFF)
                  : AppTheme.navyMid,
              elevation: 3,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(16),
              ),
              icon: const Icon(Icons.add_rounded),
              label: const Text(
                'Theo dõi số',
                style: TextStyle(fontWeight: FontWeight.w700),
              ),
            )
          : null,
      body: SafeArea(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const Padding(
              padding: EdgeInsets.fromLTRB(16, 14, 16, 10),
              child: Text(
                'Phân tích SMS lừa đảo',
                style: TextStyle(
                  fontSize: 25,
                  fontWeight: FontWeight.w800,
                  letterSpacing: -0.5,
                  height: 1.15,
                ),
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 10),
              child: Row(
                children: [
                  Expanded(
                    child: TextField(
                      key: const Key('sms_analysis_search_field'),
                      controller: _searchController,
                      onChanged: (value) =>
                          setState(() => _searchQuery = value),
                      decoration: InputDecoration(
                        hintText: _activeTab == _SmsChannelTab.sms
                            ? 'Tìm kiếm đầu số hoặc tên người gửi'
                            : 'Tìm kiếm người gửi hoặc ứng dụng',
                        prefixIcon: Icon(
                          Icons.search_rounded,
                          size: 20,
                          color: colors.onSurfaceVariant,
                        ),
                        suffixIcon: _searchQuery.isNotEmpty
                            ? IconButton(
                                tooltip: 'Xóa tìm kiếm',
                                icon: const Icon(Icons.close_rounded, size: 18),
                                onPressed: () {
                                  _searchController.clear();
                                  setState(() => _searchQuery = '');
                                },
                              )
                            : null,
                        filled: true,
                        fillColor: isDark
                            ? const Color(0xFF1A2438)
                            : const Color(0xFFEEF1F6),
                        contentPadding: const EdgeInsets.symmetric(
                          horizontal: 14,
                          vertical: 11,
                        ),
                        border: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(14),
                          borderSide: BorderSide.none,
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  IconButton.filledTonal(
                    key: const Key('sms_analysis_settings_button'),
                    tooltip: 'Cài đặt phân tích tin nhắn',
                    onPressed: _openSettingsSheet,
                    icon: const Icon(Icons.settings_outlined, size: 21),
                  ),
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 10),
              child: _SmsChannelSegmentedTabs(
                selected: _activeTab,
                smsIndicator: _indicatorForTab(_SmsChannelTab.sms),
                otherAppsIndicator: _indicatorForTab(_SmsChannelTab.otherApps),
                onSelected: (tab) {
                  if (tab == _activeTab) return;
                  setState(() {
                    _activeTab = tab;
                    final currentSnapshot = _snapshot;
                    if (currentSnapshot != null) {
                      _lastSeenTimestampByTab[tab] = _maxTimestampForTab(
                        tab,
                        currentSnapshot,
                      );
                    }
                    if (tab == _SmsChannelTab.sms) {
                      _fabExtended = true;
                    }
                  });
                },
              ),
            ),
            if (missingLabels.isNotEmpty)
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 0, 16, 10),
                child: _SmsMissingPermissionBanner(
                  missingLabels: missingLabels,
                  hasPermanentlyDenied: hasPermanentlyDenied,
                  onAction: () async {
                    if (hasPermanentlyDenied) {
                      await _permissionController.gateway.openAppSettings();
                    } else {
                      await _permissionController.ensureSmsTabPermissions();
                    }
                    if (mounted) {
                      await _refresh(showLoader: false);
                    }
                  },
                ),
              ),
            Expanded(
              child: _loading
                  ? const TabSkeleton()
                  : TabContentReveal(
                      child: NotificationListener<ScrollNotification>(
                        onNotification: _handleListScrollNotification,
                        child: RefreshIndicator(
                          onRefresh: () => _refresh(showLoader: false),
                          child: senders.isEmpty
                              ? _buildEmptyState(context)
                              : ListView.separated(
                                  physics:
                                      const AlwaysScrollableScrollPhysics(),
                                  padding: const EdgeInsets.only(bottom: 96),
                                  itemCount: senders.length,
                                  separatorBuilder: (_, _) => Divider(
                                    height: 1,
                                    indent: 74,
                                    endIndent: 16,
                                    color: isDark
                                        ? const Color(0xFF233047)
                                        : AppTheme.border,
                                  ),
                                  itemBuilder: (context, index) {
                                    final sender = senders[index];
                                    return Dismissible(
                                      key: ValueKey(
                                        'watched_sender_dismiss_${sender.canonicalSender}',
                                      ),
                                      direction:
                                          sender.isWatched || sender.isZalo
                                          ? DismissDirection.endToStart
                                          : DismissDirection.none,
                                      confirmDismiss: (_) =>
                                          _confirmAndRemoveSender(sender),
                                      background: Container(
                                        color: AppTheme.error,
                                        alignment: Alignment.centerRight,
                                        padding: const EdgeInsets.symmetric(
                                          horizontal: 22,
                                        ),
                                        child: const Icon(
                                          Icons.notifications_off_outlined,
                                          color: Colors.white,
                                        ),
                                      ),
                                      child: _WatchedSmsSenderRow(
                                        sender: sender,
                                        onTap: () => _openSenderThread(sender),
                                      ),
                                    );
                                  },
                                ),
                        ),
                      ),
                    ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildEmptyState(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final hasAnyInTab = _channelSenders.isNotEmpty;
    final isFilteredEmpty = hasAnyInTab && _searchQuery.trim().isNotEmpty;
    final isOtherApps = _activeTab == _SmsChannelTab.otherApps;

    return ListView(
      physics: const AlwaysScrollableScrollPhysics(),
      padding: const EdgeInsets.fromLTRB(28, 56, 28, 96),
      children: [
        Icon(
          isFilteredEmpty
              ? Icons.search_off_rounded
              : isOtherApps
              ? Icons.forum_outlined
              : Icons.sms_outlined,
          size: 46,
          color: colors.onSurfaceVariant,
        ),
        const SizedBox(height: 14),
        Text(
          isFilteredEmpty
              ? (isOtherApps
                    ? 'Không tìm thấy người gửi phù hợp'
                    : 'Không tìm thấy đầu số phù hợp')
              : isOtherApps
              ? 'Chưa có tin nhắn ứng dụng nào được phân tích'
              : 'Chưa có đầu số SMS nào được theo dõi',
          textAlign: TextAlign.center,
          style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w700),
        ),
        const SizedBox(height: 8),
        Text(
          isFilteredEmpty
              ? 'Thử nhập từ khóa khác để tìm kiếm.'
              : isOtherApps
              ? 'Bật theo dõi ứng dụng nhắn tin như Zalo trong phần cài đặt để ScamShield tự động phân tích tin nhắn mới.'
              : 'Chọn các đầu số hoặc tên người gửi bạn muốn ScamShield tự động phân tích khi có tin nhắn mới đến.',
          textAlign: TextAlign.center,
          style: TextStyle(
            fontSize: 14,
            height: 1.45,
            color: colors.onSurfaceVariant,
          ),
        ),
        const SizedBox(height: 18),
        Center(
          child: isFilteredEmpty
              ? OutlinedButton(
                  onPressed: () {
                    _searchController.clear();
                    setState(() => _searchQuery = '');
                  },
                  child: const Text('Xóa tìm kiếm'),
                )
              : isOtherApps
              ? FilledButton.icon(
                  key: const Key('sms_other_apps_open_settings_button'),
                  onPressed: _openSettingsSheet,
                  icon: const Icon(Icons.settings_outlined, size: 18),
                  label: const Text('Mở cài đặt'),
                )
              : FilledButton.icon(
                  key: const Key('sms_empty_add_button'),
                  onPressed: _openAddWatchedSenderSheet,
                  icon: const Icon(Icons.add_rounded, size: 18),
                  label: const Text('Chọn đầu số theo dõi'),
                ),
        ),
      ],
    );
  }
}

class _SmsChannelSegmentedTabs extends StatelessWidget {
  const _SmsChannelSegmentedTabs({
    required this.selected,
    required this.onSelected,
    this.smsIndicator = _SmsTabIndicator.none,
    this.otherAppsIndicator = _SmsTabIndicator.none,
  });

  final _SmsChannelTab selected;
  final ValueChanged<_SmsChannelTab> onSelected;
  final _SmsTabIndicator smsIndicator;
  final _SmsTabIndicator otherAppsIndicator;

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final trackColor = isDark
        ? const Color(0xFF1A2438)
        : const Color(0xFFEEF1F6);
    final activeBg = isDark ? const Color(0xFF2B3B58) : Colors.white;
    final activeFg = isDark ? const Color(0xFFEAF1FF) : AppTheme.navy;
    final inactiveFg = Theme.of(context).colorScheme.onSurfaceVariant;

    Widget buildIndicator(_SmsChannelTab tab, _SmsTabIndicator indicator) {
      switch (indicator) {
        case _SmsTabIndicator.none:
          return const SizedBox.shrink();
        case _SmsTabIndicator.analyzing:
          return Padding(
            padding: const EdgeInsets.only(left: 6),
            child: SizedBox(
              key: Key('sms_tab_analyzing_indicator_${tab.name}'),
              width: 10,
              height: 10,
              child: CircularProgressIndicator(
                strokeWidth: 1.8,
                color: isDark ? AppTheme.shieldBlue : AppTheme.blue,
              ),
            ),
          );
        case _SmsTabIndicator.newScam:
        case _SmsTabIndicator.newSafe:
          final dotColor = indicator == _SmsTabIndicator.newScam
              ? AppTheme.error
              : AppTheme.blue;
          return Padding(
            padding: const EdgeInsets.only(left: 6),
            child: Container(
              key: Key('sms_tab_new_indicator_${tab.name}'),
              width: 8,
              height: 8,
              decoration: BoxDecoration(
                color: dotColor,
                shape: BoxShape.circle,
              ),
            ),
          );
      }
    }

    Widget buildTab(
      _SmsChannelTab tab,
      String label,
      Key key,
      _SmsTabIndicator indicator,
    ) {
      final active = tab == selected;
      return Expanded(
        child: GestureDetector(
          key: key,
          onTap: () => onSelected(tab),
          behavior: HitTestBehavior.opaque,
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 180),
            curve: Curves.easeOutCubic,
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 8),
            decoration: BoxDecoration(
              color: active ? activeBg : Colors.transparent,
              borderRadius: BorderRadius.circular(999),
              boxShadow: active && !isDark
                  ? [
                      BoxShadow(
                        color: Colors.black.withValues(alpha: 0.06),
                        blurRadius: 6,
                        offset: const Offset(0, 2),
                      ),
                    ]
                  : null,
            ),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.center,
              mainAxisSize: MainAxisSize.min,
              children: [
                Flexible(
                  child: Text(
                    label,
                    textAlign: TextAlign.center,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 13,
                      fontWeight: active ? FontWeight.w700 : FontWeight.w500,
                      color: active ? activeFg : inactiveFg,
                    ),
                  ),
                ),
                buildIndicator(tab, indicator),
              ],
            ),
          ),
        ),
      );
    }

    return Container(
      padding: const EdgeInsets.all(3),
      decoration: BoxDecoration(
        color: trackColor,
        borderRadius: BorderRadius.circular(999),
      ),
      child: Row(
        children: [
          buildTab(
            _SmsChannelTab.sms,
            'SMS',
            const Key('sms_screen_tab_sms'),
            smsIndicator,
          ),
          buildTab(
            _SmsChannelTab.otherApps,
            'Ứng dụng khác',
            const Key('sms_screen_tab_other_apps'),
            otherAppsIndicator,
          ),
        ],
      ),
    );
  }
}

class _WatchedSmsSenderRow extends StatelessWidget {
  const _WatchedSmsSenderRow({required this.sender, required this.onTap});

  final WatchedSmsSenderSummary sender;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final isDark = theme.brightness == Brightness.dark;
    final latestBadge = sender.latestBadge;
    final isScam = latestBadge == SmsUiBadge.scamRisk;
    final latestAt = sender.latestReceivedAt;
    final timeLabel = latestAt != null ? formatSmsListTime(latestAt) : '';
    final previewText = sender.latestBodyPreview.isNotEmpty
        ? sender.latestBodyPreview
        : sender.latestMessageId.startsWith('cloud:MESSAGE:')
        ? 'Kết quả đã đồng bộ'
        : 'Chưa có tin nhắn mới từ khi theo dõi';

    return InkWell(
      key: Key('watched_sender_row_${sender.canonicalSender}'),
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Padding(
              padding: const EdgeInsets.only(top: 2),
              child: SmsSenderAvatar(
                displaySender: sender.displaySender,
                isScamRisk: isScam,
                radius: 22,
              ),
            ),
            const SizedBox(width: 14),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: Row(
                          children: [
                            Flexible(
                              child: Text(
                                sender.displaySender,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  fontSize: 16,
                                  fontWeight: FontWeight.w700,
                                  color: isScam
                                      ? (isDark
                                            ? const Color(0xFFFCA5A5)
                                            : AppTheme.error)
                                      : colors.onSurface,
                                  fontFeatures: const [
                                    FontFeature.tabularFigures(),
                                  ],
                                ),
                              ),
                            ),
                            if (!sender.isWatched && !sender.isZalo)
                              const Icon(
                                Icons.notifications_off_outlined,
                                size: 16,
                              ),
                            if (sender.isZalo) ...[
                              const SizedBox(width: 6),
                              Container(
                                key: Key(
                                  'watched_sender_zalo_badge_${sender.canonicalSender}',
                                ),
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 6,
                                  vertical: 2,
                                ),
                                decoration: BoxDecoration(
                                  color: isDark
                                      ? const Color(0xFF1D3352)
                                      : const Color(0xFFEAF3FF),
                                  borderRadius: BorderRadius.circular(999),
                                ),
                                child: Text(
                                  'Zalo',
                                  style: TextStyle(
                                    fontSize: 11,
                                    fontWeight: FontWeight.w700,
                                    color: isDark
                                        ? const Color(0xFF9ACCFF)
                                        : AppTheme.navyMid,
                                  ),
                                ),
                              ),
                            ],
                          ],
                        ),
                      ),
                      if (timeLabel.isNotEmpty) ...[
                        const SizedBox(width: 8),
                        Text(
                          timeLabel,
                          style: TextStyle(
                            fontSize: 12.5,
                            color: colors.onSurfaceVariant,
                            fontFeatures: const [FontFeature.tabularFigures()],
                          ),
                        ),
                      ],
                      const SizedBox(width: 2),
                      Icon(
                        Icons.chevron_right_rounded,
                        size: 18,
                        color: colors.onSurfaceVariant,
                      ),
                    ],
                  ),
                  const SizedBox(height: 3),
                  Text(
                    previewText,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 13.5,
                      color: colors.onSurfaceVariant,
                    ),
                  ),
                  if (latestBadge != null || sender.messageCount > 0) ...[
                    const SizedBox(height: 7),
                    Wrap(
                      spacing: 6,
                      runSpacing: 4,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        if (latestBadge != null)
                          SmsStatusBadgeWidget(
                            badge: latestBadge,
                            compact: true,
                          ),
                        if (sender.messageCount > 0)
                          Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 8,
                              vertical: 3,
                            ),
                            decoration: BoxDecoration(
                              color: isDark
                                  ? const Color(0xFF1F2B42)
                                  : AppTheme.muted,
                              borderRadius: BorderRadius.circular(999),
                            ),
                            child: Text(
                              '${sender.messageCount} tin',
                              style: TextStyle(
                                fontSize: 11.5,
                                fontWeight: FontWeight.w600,
                                color: colors.onSurfaceVariant,
                                fontFeatures: const [
                                  FontFeature.tabularFigures(),
                                ],
                              ),
                            ),
                          ),
                      ],
                    ),
                  ],
                  if (latestBadge == SmsUiBadge.analyzing) ...[
                    const SizedBox(height: 8),
                    ClipRRect(
                      borderRadius: BorderRadius.circular(999),
                      child: LinearProgressIndicator(
                        key: Key(
                          'watched_sender_analyzing_bar_${sender.canonicalSender}',
                        ),
                        minHeight: 2.5,
                        color: isDark ? AppTheme.shieldBlue : AppTheme.blue,
                        backgroundColor: isDark
                            ? const Color(0xFF1F3250)
                            : const Color(0xFFE0ECF8),
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _SmsMissingPermissionBanner extends StatelessWidget {
  const _SmsMissingPermissionBanner({
    required this.missingLabels,
    required this.hasPermanentlyDenied,
    required this.onAction,
  });

  final List<String> missingLabels;
  final bool hasPermanentlyDenied;
  final VoidCallback onAction;

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final bg = isDark ? const Color(0xFF3E181E) : AppTheme.errorSurface;
    final border = isDark ? const Color(0xFF6B2A30) : AppTheme.errorBorder;
    final fg = isDark ? const Color(0xFFFCA5A5) : AppTheme.error;
    final joined = missingLabels.join(', ');
    final message = hasPermanentlyDenied
        ? 'Thiếu quyền: $joined. Một số quyền đang bị khóa, hãy bật lại trong Cài đặt Android.'
        : 'Thiếu quyền: $joined. Tính năng tự động phân tích SMS đang bị hạn chế.';

    return Container(
      key: const Key('sms_missing_permission_notice'),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: border),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          Icon(Icons.shield_outlined, size: 19, color: fg),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              message,
              style: TextStyle(fontSize: 12.5, height: 1.4, color: fg),
            ),
          ),
          const SizedBox(width: 8),
          TextButton(
            key: const Key('sms_permission_banner_action'),
            onPressed: onAction,
            style: TextButton.styleFrom(
              foregroundColor: fg,
              visualDensity: VisualDensity.compact,
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
            ),
            child: Text(
              hasPermanentlyDenied ? 'Cài đặt' : 'Cấp quyền',
              style: const TextStyle(fontWeight: FontWeight.w700),
            ),
          ),
        ],
      ),
    );
  }
}
