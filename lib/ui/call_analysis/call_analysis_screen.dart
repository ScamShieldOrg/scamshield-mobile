import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:provider/provider.dart';

import '../../app/android_permissions.dart';
import '../../app/protection_sync_model.dart';
import '../../core/config/api_config.dart';
import '../../core/theme/app_theme.dart';
import '../shared/guest_menu.dart';
import '../shared/scamshield_navigation.dart';
import '../shared/tab_content_reveal.dart';
import '../shared/tab_skeleton.dart';
import 'blocked_calls_history_sheet.dart';
import 'call_analysis_channel.dart';
import 'call_analysis_detail_screen.dart';
import 'call_analysis_models.dart';
import 'call_recording_picker_sheet.dart';

Future<bool> _confirmCallRemoval(BuildContext context) async {
  final sync = context.read<ProtectionSyncModel?>();
  if (sync == null || sync.options?.contains('CALL') == false) return true;
  final owner = sync.owner;
  final accepted = await showDialog<bool>(
    context: context,
    builder: (dialog) => AlertDialog(
      title: const Text('Xóa kết quả phân tích cuộc gọi?'),
      content: const Text(
        'Kết quả sẽ bị xóa trên thiết bị này. Nếu đang đồng bộ cuộc gọi, kết quả cũng sẽ bị xóa trên cloud và các thiết bị khác. File ghi âm và bản chép lời trên máy chủ vẫn được giữ.',
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(dialog, false),
          child: const Text('Hủy'),
        ),
        FilledButton(
          onPressed: () => Navigator.pop(dialog, true),
          child: const Text('Xóa'),
        ),
      ],
    ),
  );
  return accepted == true && context.mounted && sync.owner == owner;
}

class CallAnalysisScreen extends StatefulWidget {
  const CallAnalysisScreen({
    super.key,
    this.accessToken,
    this.onSignOut,
    this.onLightModeChanged,
    this.gateway = const MethodChannelCallAnalysisGateway(),
    this.permissionGateway,
    this.initialOpenBlockedHistory = false,
    this.initialExpandedBlockedNumber,
  });

  final String? accessToken;
  final VoidCallback? onSignOut;
  final ValueChanged<bool>? onLightModeChanged;
  final CallAnalysisGateway gateway;
  final AndroidPermissionGateway? permissionGateway;
  final bool initialOpenBlockedHistory;
  final String? initialExpandedBlockedNumber;

  @override
  State<CallAnalysisScreen> createState() => _CallAnalysisScreenState();
}

class _CallAnalysisScreenState extends State<CallAnalysisScreen>
    with WidgetsBindingObserver {
  final _searchController = TextEditingController();

  late AndroidPermissionController _permissionController;
  AndroidPermissionController? _ownedPermissionController;
  bool _didAutoRequestOnEntry = false;

  CallAnalysisSnapshot? _snapshot;
  CallFilterTab _filter = CallFilterTab.all;
  String _searchQuery = '';
  bool _loading = true;
  bool _fabExtended = true;
  bool _didAutoOpenBlockedHistory = false;
  bool _blockedHistorySheetOpen = false;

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
    await _permissionController.ensureCallTabPermissions();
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
    final hasAnalyzing =
        _snapshot?.analyzedCalls.any((c) => c.isAnalyzing) ?? false;
    if (hasAnalyzing) {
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
      setState(() {
        _snapshot = snapshot;
        _loading = false;
      });
      _syncAnalyzingTimer();
      _maybeOpenInitialBlockedHistory();
    } catch (_) {
      if (mounted) setState(() => _loading = false);
    }
  }

  void _maybeOpenInitialBlockedHistory() {
    if (!widget.initialOpenBlockedHistory ||
        _didAutoOpenBlockedHistory ||
        _snapshot == null ||
        !mounted) {
      return;
    }
    _didAutoOpenBlockedHistory = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _openBlockedHistorySheet(
        initialExpandedNumber: widget.initialExpandedBlockedNumber,
      );
    });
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

  Future<void> _openBlockedHistorySheet({String? initialExpandedNumber}) async {
    if (_blockedHistorySheetOpen) return;
    var current = _snapshot;
    if (current == null) {
      await _refresh(showLoader: false);
      if (!mounted) return;
      current = _snapshot;
      if (current == null) return;
    }
    _blockedHistorySheetOpen = true;
    try {
      await showBlockedCallsHistorySheet(
        context,
        initialSnapshot: current,
        gateway: widget.gateway,
        permissionController: _permissionController,
        onChanged: () => _refresh(showLoader: false),
        initialExpandedNumber: initialExpandedNumber,
      );
    } finally {
      _blockedHistorySheetOpen = false;
    }
  }

  List<AnalyzedCallItem> get _filteredCalls {
    final calls = _snapshot?.analyzedCalls ?? const <AnalyzedCallItem>[];
    return calls
        .where(
          (item) =>
              item.matchesFilter(_filter) && item.matchesSearch(_searchQuery),
        )
        .toList(growable: false);
  }

  Future<void> _deleteCall(AnalyzedCallItem item) async {
    await widget.gateway.deleteAnalyzedCall(item.id);
    if (!mounted) return;
    await _refresh(showLoader: false);
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          content: Text('Đã xóa cuộc gọi ${item.formattedPhoneNumber}.'),
        ),
      );
  }

  Future<void> _openDetail(AnalyzedCallItem item) async {
    final snapshot = _snapshot;
    final blacklisted = snapshot?.isNumberBlacklisted(item.callNumber) ?? false;
    final screeningRoleAvailable = snapshot?.callScreeningRoleAvailable ?? true;
    final screeningRoleHeld = snapshot?.callScreeningRoleHeld ?? false;
    final redirectionRoleAvailable =
        snapshot?.callRedirectionRoleAvailable ?? true;
    final redirectionRoleHeld = snapshot?.callRedirectionRoleHeld ?? false;
    final screeningEnabled = snapshot?.callScreeningEnabled ?? true;
    final contactsGranted = snapshot?.contactsPermissionGranted ?? false;
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => CallAnalysisDetailScreen(
          initialRecord: item,
          gateway: widget.gateway,
          initialBlacklisted: blacklisted,
          initialCallScreeningRoleAvailable: screeningRoleAvailable,
          initialCallScreeningRoleHeld: screeningRoleHeld,
          initialCallRedirectionRoleAvailable: redirectionRoleAvailable,
          initialCallRedirectionRoleHeld: redirectionRoleHeld,
          initialCallScreeningEnabled: screeningEnabled,
          initialContactsPermissionGranted: contactsGranted,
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

  List<String> _missingPermissionLabels() {
    final permSnapshot = _permissionController.snapshot;
    if (permSnapshot != null && permSnapshot.supported) {
      return permSnapshot.missingCallLabels;
    }
    final snapshot = _snapshot;
    if (snapshot == null || snapshot.hasAllPermissions) {
      return const [];
    }
    return [
      if (!snapshot.phoneStateGranted) 'Cuộc gọi',
      if (!snapshot.callLogGranted) 'Nhật ký cuộc gọi',
      if (!snapshot.audioGranted) 'Âm thanh',
      if (!snapshot.notificationGranted) 'Thông báo',
    ];
  }

  Future<bool> _ensureReadyForScan() async {
    final current =
        _permissionController.snapshot ?? await _permissionController.refresh();
    if (!mounted) return false;
    if (!current.supported) {
      return true;
    }
    var latest = current;
    if (!latest.hasCallRuntimePermissions) {
      latest = await _permissionController.ensureScanPermissions();
      if (!mounted) return false;
      await _refresh(showLoader: false);
      if (!mounted) return false;
    }
    if (latest.openedSettings) {
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(
          const SnackBar(
            content: Text(
              'Vui lòng bật quyền Cuộc gọi và Âm thanh trong Cài đặt Android rồi thử quét lại.',
            ),
          ),
        );
      return false;
    }
    if (!latest.audio.isGranted) {
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(
          const SnackBar(
            content: Text(
              'Chưa có quyền truy cập âm thanh để quét bản ghi âm cuộc gọi.',
            ),
          ),
        );
      return false;
    }
    return true;
  }

  Future<void> _openRecordingPicker() async {
    final ready = await _ensureReadyForScan();
    if (!ready || !mounted) return;
    final selection = await showCallRecordingPickerSheet(
      context,
      gateway: widget.gateway,
      permissionController: _permissionController,
    );
    if (!mounted || selection == null) return;
    await _refresh(showLoader: false);
    if (!mounted) return;
    final targetRecord = _resolveSelectedRecord(selection);
    if (targetRecord != null) {
      await _openDetail(targetRecord);
    }
  }

  AnalyzedCallItem? _resolveSelectedRecord(
    CallRecordingPickerSelection selection,
  ) {
    final calls = _snapshot?.analyzedCalls ?? const <AnalyzedCallItem>[];
    if (selection.recordId.isNotEmpty) {
      final match = calls.where((c) => c.id == selection.recordId).firstOrNull;
      if (match != null) return match;
    }
    return selection.admittedRecord;
  }

  void _openSettingsSheet() {
    final current = _snapshot;
    if (current == null) return;
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      backgroundColor: Colors.transparent,
      elevation: 0,
      builder: (sheetContext) => _CallAnalysisSettingsSheet(
        initialSnapshot: current,
        permissionController: _permissionController,
        gateway: widget.gateway,
        onChanged: () => _refresh(showLoader: false),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final isDark = theme.brightness == Brightness.dark;
    final calls = _filteredCalls;
    final missingLabels = _missingPermissionLabels();
    final hasPermanentlyDenied =
        _permissionController.snapshot?.hasCallRuntimePermanentlyDenied ??
        false;
    final blockedCount = _snapshot?.totalBlockedCallsCount ?? 0;

    return Scaffold(
      endDrawer: GuestMenu(
        onSignOut: widget.onSignOut,
        onLightModeChanged: widget.onLightModeChanged,
      ),
      bottomNavigationBar: ScamShieldNavigation(
        selected: ScamShieldTab.callAnalysis,
        onSignOut: widget.onSignOut,
        onLightModeChanged: widget.onLightModeChanged,
      ),
      floatingActionButton: FloatingActionButton.extended(
        key: const Key('call_analysis_blocked_history_fab'),
        isExtended: _fabExtended,
        onPressed: _openBlockedHistorySheet,
        tooltip: 'Lịch sử cuộc gọi đã chặn',
        backgroundColor: isDark
            ? const Color(0xFF223859)
            : const Color(0xFFDCEBFF),
        foregroundColor: isDark ? const Color(0xFF9ACCFF) : AppTheme.navyMid,
        elevation: 3,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        icon: const Icon(Icons.phone_disabled_rounded),
        label: Text(
          blockedCount > 0 ? 'Đã chặn ($blockedCount)' : 'Đã chặn',
          style: const TextStyle(
            fontWeight: FontWeight.w700,
            fontFeatures: [FontFeature.tabularFigures()],
          ),
        ),
      ),
      body: SafeArea(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const Padding(
              padding: EdgeInsets.fromLTRB(16, 14, 16, 10),
              child: Text(
                'Phân tích cuộc gọi lừa đảo',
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
                      key: const Key('call_analysis_search_field'),
                      controller: _searchController,
                      onChanged: (value) =>
                          setState(() => _searchQuery = value),
                      decoration: InputDecoration(
                        hintText: 'Tìm số điện thoại hoặc lời thoại',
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
                    key: const Key('call_analysis_refresh_button'),
                    tooltip: 'Chọn bản ghi âm để phân tích',
                    onPressed: _openRecordingPicker,
                    icon: const Icon(Icons.audio_file_rounded, size: 20),
                  ),
                  const SizedBox(width: 6),
                  IconButton.filledTonal(
                    key: const Key('call_analysis_settings_button'),
                    tooltip: 'Cài đặt phân tích cuộc gọi',
                    onPressed: _openSettingsSheet,
                    icon: const Icon(Icons.tune_rounded, size: 20),
                  ),
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 10),
              child: _SegmentedFilterPill(
                selected: _filter,
                onSelected: (next) => setState(() => _filter = next),
              ),
            ),
            if (missingLabels.isNotEmpty)
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 0, 16, 10),
                child: _MissingPermissionNotice(
                  missingLabels: missingLabels,
                  hasPermanentlyDenied: hasPermanentlyDenied,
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
                          child: calls.isEmpty
                              ? _buildEmptyState(context)
                              : ListView.separated(
                                  physics:
                                      const AlwaysScrollableScrollPhysics(),
                                  padding: const EdgeInsets.only(bottom: 96),
                                  itemCount: calls.length,
                                  separatorBuilder: (_, _) => Divider(
                                    height: 1,
                                    indent: 74,
                                    endIndent: 16,
                                    color: isDark
                                        ? const Color(0xFF233047)
                                        : AppTheme.border,
                                  ),
                                  itemBuilder: (context, index) {
                                    final item = calls[index];
                                    return Dismissible(
                                      key: ValueKey('call_row_${item.id}'),
                                      direction: DismissDirection.endToStart,
                                      background: Container(
                                        color: AppTheme.error,
                                        alignment: Alignment.centerRight,
                                        padding: const EdgeInsets.symmetric(
                                          horizontal: 22,
                                        ),
                                        child: const Icon(
                                          Icons.delete_outline_rounded,
                                          color: Colors.white,
                                        ),
                                      ),
                                      confirmDismiss: (_) =>
                                          _confirmCallRemoval(context),
                                      onDismissed: (_) => _deleteCall(item),
                                      child: _CallRecentsRow(
                                        item: item,
                                        onTap: () => _openDetail(item),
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
    final hasAnyRecords = (_snapshot?.analyzedCalls.isNotEmpty ?? false);
    final isFilteredEmpty =
        hasAnyRecords &&
        (_filter != CallFilterTab.all || _searchQuery.trim().isNotEmpty);

    return ListView(
      physics: const AlwaysScrollableScrollPhysics(),
      padding: const EdgeInsets.fromLTRB(28, 56, 28, 96),
      children: [
        Icon(
          isFilteredEmpty
              ? Icons.search_off_rounded
              : Icons.phone_in_talk_outlined,
          size: 46,
          color: colors.onSurfaceVariant,
        ),
        const SizedBox(height: 14),
        Text(
          isFilteredEmpty
              ? 'Không tìm thấy cuộc gọi phù hợp'
              : 'Chưa có cuộc gọi nào được phân tích',
          textAlign: TextAlign.center,
          style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w700),
        ),
        const SizedBox(height: 8),
        Text(
          isFilteredEmpty
              ? 'Thử đổi bộ lọc hoặc từ khóa tìm kiếm.'
              : 'Cuộc gọi không ghi âm sẽ không hiển thị tại đây. Khi máy lưu file ghi âm sau cuộc gọi, hệ thống tự động phân tích hoặc bạn có thể chạm nút chọn bản ghi âm ở trên để chọn tệp cần phân tích.',
          textAlign: TextAlign.center,
          style: TextStyle(
            fontSize: 14,
            height: 1.45,
            color: colors.onSurfaceVariant,
          ),
        ),
        if (isFilteredEmpty) ...[
          const SizedBox(height: 18),
          Center(
            child: OutlinedButton(
              onPressed: () {
                _searchController.clear();
                setState(() {
                  _filter = CallFilterTab.all;
                  _searchQuery = '';
                });
              },
              child: const Text('Xóa bộ lọc'),
            ),
          ),
        ],
      ],
    );
  }
}

class _SegmentedFilterPill extends StatelessWidget {
  const _SegmentedFilterPill({
    required this.selected,
    required this.onSelected,
  });

  final CallFilterTab selected;
  final ValueChanged<CallFilterTab> onSelected;

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final trackColor = isDark
        ? const Color(0xFF1A2438)
        : const Color(0xFFEEF1F6);
    final activeBg = isDark ? const Color(0xFF2B3B58) : Colors.white;
    final activeFg = Theme.of(context).colorScheme.onSurface;
    final inactiveFg = Theme.of(context).colorScheme.onSurfaceVariant;

    Widget buildTab(CallFilterTab tab, String label) {
      final active = tab == selected;
      return Expanded(
        child: GestureDetector(
          key: Key('filter_tab_${tab.name}'),
          onTap: () => onSelected(tab),
          behavior: HitTestBehavior.opaque,
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 180),
            curve: Curves.easeOutCubic,
            padding: const EdgeInsets.symmetric(vertical: 8),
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
          buildTab(CallFilterTab.all, 'Tất cả'),
          buildTab(CallFilterTab.scam, 'Lừa đảo'),
          buildTab(CallFilterTab.safe, 'An toàn'),
        ],
      ),
    );
  }
}

class _CallRecentsRow extends StatelessWidget {
  const _CallRecentsRow({required this.item, required this.onTap});

  final AnalyzedCallItem item;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final isDark = theme.brightness == Brightness.dark;
    final isOutgoing = item.direction == CallDirection.outgoing;
    final avatarBg = item.isScamRisk
        ? (isDark ? const Color(0xFF3E181E) : AppTheme.errorSurface)
        : (isDark ? const Color(0xFF22304A) : const Color(0xFFE7EDF7));
    final avatarFg = item.isScamRisk
        ? (isDark ? const Color(0xFFFCA5A5) : AppTheme.error)
        : (isDark ? const Color(0xFF9ACCFF) : AppTheme.navyMid);
    final numberColor = item.isScamRisk
        ? (isDark ? const Color(0xFFFCA5A5) : AppTheme.error)
        : colors.onSurface;

    return InkWell(
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
        child: Row(
          children: [
            CircleAvatar(
              radius: 22,
              backgroundColor: avatarBg,
              foregroundColor: avatarFg,
              child: Icon(
                item.isScamRisk ? Icons.gpp_bad_outlined : Icons.person_rounded,
                size: 22,
              ),
            ),
            const SizedBox(width: 14),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    item.formattedPhoneNumber,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 16,
                      fontWeight: FontWeight.w700,
                      color: numberColor,
                      fontFeatures: const [FontFeature.tabularFigures()],
                    ),
                  ),
                  const SizedBox(height: 3),
                  Row(
                    children: [
                      Icon(
                        isOutgoing
                            ? Icons.call_made_rounded
                            : Icons.call_received_rounded,
                        size: 13.5,
                        color: colors.onSurfaceVariant,
                      ),
                      const SizedBox(width: 4),
                      Text(
                        '${item.directionLabel} · ${formatCallDuration(item.durationSec)}',
                        style: TextStyle(
                          fontSize: 12.5,
                          color: colors.onSurfaceVariant,
                          fontFeatures: const [FontFeature.tabularFigures()],
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 6),
                  _RowStatusBadge(item: item),
                ],
              ),
            ),
            const SizedBox(width: 8),
            Text(
              formatCallListTime(item.answeredAt),
              style: TextStyle(
                fontSize: 13,
                color: colors.onSurfaceVariant,
                fontFeatures: const [FontFeature.tabularFigures()],
              ),
            ),
            const SizedBox(width: 6),
            Container(
              width: 28,
              height: 28,
              alignment: Alignment.center,
              decoration: BoxDecoration(
                color: isDark
                    ? const Color(0xFF1F2B42)
                    : const Color(0xFFEFF4FA),
                shape: BoxShape.circle,
              ),
              child: Icon(
                Icons.info_outline_rounded,
                size: 17,
                color: isDark ? const Color(0xFF9ACCFF) : AppTheme.blue,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _RowStatusBadge extends StatelessWidget {
  const _RowStatusBadge({required this.item});

  final AnalyzedCallItem item;

  @override
  Widget build(BuildContext context) {
    final brightness = Theme.of(context).brightness;
    final isDark = brightness == Brightness.dark;
    final verified = AppTheme.verifiedColors(brightness);

    late final String label;
    late final Color bg;
    late final Color fg;
    var showSpinner = false;

    if (item.isAnalyzing) {
      final pct = normalizeAnalysisProgressPercent(item.uploadProgress);
      if (item.isRetrying) {
        label = pct > 0 ? 'Đang thử lại $pct%' : 'Đang thử lại';
      } else {
        label = pct > 0 ? 'Đang phân tích $pct%' : 'Đang phân tích';
      }
      bg = isDark ? const Color(0xFF1F3250) : const Color(0xFFEAF3FF);
      fg = isDark ? const Color(0xFF9ACCFF) : AppTheme.blue;
      showSpinner = true;
    } else if (item.isFailed) {
      final isNetworkError =
          item.resolvedErrorType == CallAnalysisErrorType.network;
      label = isNetworkError ? 'Lỗi đường truyền' : 'Lỗi phân tích';
      bg = isNetworkError
          ? (isDark ? const Color(0xFF25324B) : const Color(0xFFE9EFF8))
          : (isDark ? const Color(0xFF3E2A14) : const Color(0xFFFFFBEB));
      fg = isNetworkError
          ? (isDark ? const Color(0xFF9ACCFF) : AppTheme.navyMid)
          : (isDark ? const Color(0xFFFCD34D) : const Color(0xFFB45309));
    } else if (item.verdict == CallVerdict.scamRisk) {
      label = 'Nguy cơ lừa đảo';
      bg = isDark ? const Color(0xFF3E181E) : AppTheme.errorSurface;
      fg = isDark ? const Color(0xFFFCA5A5) : AppTheme.error;
    } else if (item.verdict == CallVerdict.lowRisk) {
      label = 'An toàn';
      bg = verified.background;
      fg = verified.foreground;
    } else {
      label = 'Đã phân tích · Chưa rõ';
      bg = isDark ? const Color(0xFF232D40) : AppTheme.muted;
      fg = Theme.of(context).colorScheme.onSurfaceVariant;
    }

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 3.5),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(999),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (showSpinner) ...[
            SizedBox(
              width: 10,
              height: 10,
              child: CircularProgressIndicator(strokeWidth: 1.8, color: fg),
            ),
            const SizedBox(width: 6),
          ],
          Text(
            label,
            style: TextStyle(
              fontSize: 11.5,
              fontWeight: FontWeight.w700,
              color: fg,
            ),
          ),
        ],
      ),
    );
  }
}

class _MissingPermissionNotice extends StatelessWidget {
  const _MissingPermissionNotice({
    required this.missingLabels,
    required this.hasPermanentlyDenied,
  });

  final List<String> missingLabels;
  final bool hasPermanentlyDenied;

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final bg = isDark ? const Color(0xFF3E181E) : AppTheme.errorSurface;
    final border = isDark ? const Color(0xFF6B2A30) : AppTheme.errorBorder;
    final fg = isDark ? const Color(0xFFFCA5A5) : AppTheme.error;
    final joined = missingLabels.join(', ');
    final message = hasPermanentlyDenied
        ? 'Thiếu quyền: $joined. Một số quyền đang bị khóa, hãy bật lại trong Cài đặt Android.'
        : 'Thiếu quyền: $joined. Tính năng tự động quét hoặc chặn cuộc gọi đang bị hạn chế.';

    return Container(
      key: const Key('call_missing_permission_notice'),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: border),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.only(top: 1),
            child: Icon(Icons.shield_outlined, size: 19, color: fg),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              message,
              style: TextStyle(fontSize: 12.5, height: 1.4, color: fg),
            ),
          ),
        ],
      ),
    );
  }
}

class _CallAnalysisSettingsSheet extends StatefulWidget {
  const _CallAnalysisSettingsSheet({
    required this.initialSnapshot,
    required this.permissionController,
    required this.gateway,
    required this.onChanged,
  });

  final CallAnalysisSnapshot initialSnapshot;
  final AndroidPermissionController permissionController;
  final CallAnalysisGateway gateway;
  final Future<void> Function() onChanged;

  @override
  State<_CallAnalysisSettingsSheet> createState() =>
      _CallAnalysisSettingsSheetState();
}

class _CallAnalysisSettingsSheetState
    extends State<_CallAnalysisSettingsSheet> {
  final _messengerKey = GlobalKey<ScaffoldMessengerState>();

  late bool _autoSync;
  late bool _autoBlockOnScam;
  late CallAnalysisSnapshot _snapshot;
  int _saveGeneration = 0;
  bool _togglingAutoBlock = false;
  bool _requestingContacts = false;

  @override
  void initState() {
    super.initState();
    _snapshot = widget.initialSnapshot;
    _autoSync = _snapshot.autoSyncEnabled;
    _autoBlockOnScam = _snapshot.autoBlockOnScam;
  }

  void _showSnackBar(String message, {SnackBarAction? action}) {
    final messenger =
        _messengerKey.currentState ?? ScaffoldMessenger.maybeOf(context);
    if (messenger == null) return;
    messenger
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(message), action: action));
  }

  Future<void> _reloadLocal(int generation) async {
    final fresh = await widget.gateway.getStatus();
    await widget.onChanged();
    if (!mounted || generation != _saveGeneration) return;
    setState(() {
      _snapshot = fresh;
      _autoSync = fresh.autoSyncEnabled;
      _autoBlockOnScam = fresh.autoBlockOnScam;
    });
  }

  Future<void> _save({
    String? customSuccessMessage,
    bool checkContactsAfterAutoBlock = false,
  }) async {
    final generation = ++_saveGeneration;
    final targetAutoSync = _autoSync;
    final targetAutoBlock = _autoBlockOnScam;
    try {
      await widget.gateway.saveConfig(
        autoSyncEnabled: targetAutoSync,
        apiBaseUrl: _snapshot.apiBaseUrl,
        autoBlockOnScam: targetAutoBlock,
      );
      await _reloadLocal(generation);
      if (!mounted || generation != _saveGeneration) return;
      final message =
          customSuccessMessage ??
          (checkContactsAfterAutoBlock &&
                  targetAutoBlock &&
                  !_snapshot.contactsPermissionGranted
              ? 'Đã bật tự động chặn. Hãy cấp thêm quyền Danh bạ để chặn cả số đã lưu.'
              : 'Đã lưu cài đặt phân tích cuộc gọi.');
      _showSnackBar(message);
    } catch (_) {
      try {
        await _reloadLocal(generation);
      } catch (_) {}
      if (!mounted || generation != _saveGeneration) return;
      _showSnackBar(
        'Không thể lưu cài đặt phân tích cuộc gọi. Vui lòng thử lại.',
      );
    }
  }

  Future<void> _onAutoBlockChanged(bool value) async {
    if (_togglingAutoBlock) return;
    if (!value) {
      setState(() => _autoBlockOnScam = false);
      await _save();
      return;
    }
    if (!_snapshot.callScreeningRoleAvailable) {
      setState(() => _autoBlockOnScam = false);
      _showSnackBar('Thiết bị này chưa hỗ trợ quyền chặn cuộc gọi tự động.');
      return;
    }

    setState(() => _togglingAutoBlock = true);
    try {
      final permSnapshot = widget.permissionController.snapshot;
      final usePermSnapshot = permSnapshot != null && permSnapshot.supported;
      final screeningHeld = usePermSnapshot
          ? permSnapshot.callScreeningRole.isGranted
          : _snapshot.callScreeningRoleHeld;
      if (!screeningHeld) {
        var granted = false;
        try {
          granted = await widget.gateway.requestCallScreeningRole();
        } catch (_) {
          granted = false;
        }
        if (!granted) {
          try {
            await widget.permissionController.refresh();
          } catch (_) {}
          try {
            await _reloadLocal(_saveGeneration);
          } catch (_) {}
          if (!mounted) return;
          setState(() => _autoBlockOnScam = false);
          _showSnackBar(
            'Cần cấp quyền Chặn cuộc gọi để bật tự động chặn.',
            action: SnackBarAction(
              label: 'Mở cài đặt',
              onPressed: () {
                widget.gateway.openCallScreeningSettings();
              },
            ),
          );
          return;
        }
      }

      if (!mounted) return;
      final redirectionHeld = usePermSnapshot
          ? permSnapshot.callRedirectionRole.isGranted
          : _snapshot.callRedirectionRoleHeld;
      if (_snapshot.callRedirectionRoleAvailable && !redirectionHeld) {
        try {
          await widget.gateway.requestCallRedirectionRole();
        } catch (_) {}
      }

      if (!mounted) return;
      if (!_snapshot.contactsPermissionGranted) {
        try {
          await widget.gateway.requestContactsPermissionIfNeeded(force: true);
        } catch (_) {}
      }

      try {
        await widget.permissionController.refresh();
      } catch (_) {}

      if (!mounted) return;
      setState(() => _autoBlockOnScam = true);
      await _save(checkContactsAfterAutoBlock: true);
    } finally {
      if (mounted) {
        setState(() => _togglingAutoBlock = false);
      }
    }
  }

  Future<void> _requestContactsPermission() async {
    if (_togglingAutoBlock || _requestingContacts) return;
    setState(() => _requestingContacts = true);
    try {
      try {
        await widget.gateway.requestContactsPermissionIfNeeded(force: true);
      } catch (_) {}
      try {
        await widget.permissionController.refresh();
      } catch (_) {}
      try {
        await _reloadLocal(_saveGeneration);
      } catch (_) {}
    } finally {
      if (mounted) {
        setState(() => _requestingContacts = false);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final bottomInset = MediaQuery.of(context).viewInsets.bottom;
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final isDark = theme.brightness == Brightness.dark;

    return AnimatedBuilder(
      animation: widget.permissionController,
      builder: (context, _) {
        final permSnapshot = widget.permissionController.snapshot;
        final usePermSnapshot = permSnapshot != null && permSnapshot.supported;
        final phoneOk = usePermSnapshot
            ? permSnapshot.phoneState.isGranted
            : _snapshot.phoneStateGranted;
        final callLogOk = usePermSnapshot
            ? permSnapshot.callLog.isGranted
            : _snapshot.callLogGranted;
        final audioOk = usePermSnapshot
            ? permSnapshot.audio.isGranted
            : _snapshot.audioGranted;
        final notifOk = usePermSnapshot
            ? permSnapshot.notifications.isGranted
            : _snapshot.notificationGranted;
        final showCallScreeningChip =
            usePermSnapshot && !permSnapshot.callScreeningRole.isUnavailable;

        final sheetSurfaceColor = isDark
            ? const Color(0xFF171F30)
            : Colors.white;
        final handleColor = isDark
            ? const Color(0xFF3A4964)
            : const Color(0xFFCBD5E1);
        final maxSheetHeight = MediaQuery.of(context).size.height * 0.9;

        return ScaffoldMessenger(
          key: _messengerKey,
          child: Scaffold(
            backgroundColor: Colors.transparent,
            body: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: () => Navigator.of(context).pop(),
              child: Align(
                alignment: Alignment.bottomCenter,
                child: GestureDetector(
                  onTap: () {},
                  child: Material(
                    color: sheetSurfaceColor,
                    borderRadius: const BorderRadius.vertical(
                      top: Radius.circular(28),
                    ),
                    clipBehavior: Clip.antiAlias,
                    child: ConstrainedBox(
                      constraints: BoxConstraints(maxHeight: maxSheetHeight),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          Padding(
                            padding: const EdgeInsets.only(top: 12, bottom: 8),
                            child: Center(
                              child: Container(
                                width: 36,
                                height: 4,
                                decoration: BoxDecoration(
                                  color: handleColor,
                                  borderRadius: BorderRadius.circular(999),
                                ),
                              ),
                            ),
                          ),
                          Flexible(
                            child: Padding(
                              padding: EdgeInsets.fromLTRB(
                                18,
                                0,
                                18,
                                22 + bottomInset,
                              ),
                              child: SingleChildScrollView(
                                child: Column(
                                  mainAxisSize: MainAxisSize.min,
                                  crossAxisAlignment:
                                      CrossAxisAlignment.stretch,
                                  children: [
                                    Row(
                                      children: [
                                        const Flexible(
                                          child: Text(
                                            'Cài đặt phân tích cuộc gọi',
                                            style: TextStyle(
                                              fontSize: 18,
                                              fontWeight: FontWeight.w800,
                                            ),
                                          ),
                                        ),
                                        const SizedBox(width: 6),
                                        Tooltip(
                                          key: const Key(
                                            'call_analysis_settings_tooltip',
                                          ),
                                          triggerMode: TooltipTriggerMode.tap,
                                          showDuration: const Duration(
                                            seconds: 6,
                                          ),
                                          preferBelow: true,
                                          padding: const EdgeInsets.symmetric(
                                            horizontal: 14,
                                            vertical: 12,
                                          ),
                                          margin: const EdgeInsets.symmetric(
                                            horizontal: 20,
                                          ),
                                          decoration: BoxDecoration(
                                            color: isDark
                                                ? const Color(0xFF243451)
                                                : AppTheme.navyMid,
                                            borderRadius: BorderRadius.circular(
                                              14,
                                            ),
                                            border: isDark
                                                ? Border.all(
                                                    color: const Color(
                                                      0xFF3E557B,
                                                    ),
                                                  )
                                                : null,
                                            boxShadow: [
                                              BoxShadow(
                                                color: Colors.black.withValues(
                                                  alpha: isDark ? 0.38 : 0.18,
                                                ),
                                                blurRadius: 16,
                                                offset: const Offset(0, 6),
                                              ),
                                            ],
                                          ),
                                          richMessage: TextSpan(
                                            style: const TextStyle(
                                              color: Colors.white,
                                              fontSize: 12.5,
                                              height: 1.45,
                                            ),
                                            children: [
                                              const TextSpan(
                                                text:
                                                    'Tự động phân tích sau khi cúp máy\n',
                                                style: TextStyle(
                                                  fontWeight: FontWeight.w700,
                                                ),
                                              ),
                                              const TextSpan(
                                                text:
                                                    'Tự quét file ghi âm của máy và phân tích ngay khi kết thúc cuộc gọi.\n\n',
                                              ),
                                              const TextSpan(
                                                text:
                                                    'Tự động chặn số khi phát hiện lừa đảo\n',
                                                style: TextStyle(
                                                  fontWeight: FontWeight.w700,
                                                ),
                                              ),
                                              const TextSpan(
                                                text:
                                                    'Tự động đưa số điện thoại vào danh sách chặn ScamShield ngay sau cảnh báo lừa đảo đầu tiên.',
                                              ),
                                            ],
                                          ),
                                          child: Semantics(
                                            button: true,
                                            label: 'Xem mô tả cài đặt',
                                            child: Padding(
                                              key: const Key(
                                                'call_analysis_settings_tooltip_button',
                                              ),
                                              padding: const EdgeInsets.all(6),
                                              child: Icon(
                                                Icons.info_outline_rounded,
                                                size: 19,
                                                color: colors.onSurfaceVariant,
                                              ),
                                            ),
                                          ),
                                        ),
                                      ],
                                    ),
                                    const SizedBox(height: 10),
                                    SwitchListTile(
                                      contentPadding: EdgeInsets.zero,
                                      title: const Text(
                                        'Tự động phân tích sau khi cúp máy',
                                        style: TextStyle(
                                          fontWeight: FontWeight.w600,
                                        ),
                                      ),
                                      value: _autoSync,
                                      onChanged: (value) {
                                        setState(() => _autoSync = value);
                                        _save();
                                      },
                                    ),
                                    SwitchListTile(
                                      key: const Key(
                                        'call_settings_auto_block_switch',
                                      ),
                                      contentPadding: EdgeInsets.zero,
                                      title: const Text(
                                        'Tự động chặn số khi phát hiện lừa đảo',
                                        style: TextStyle(
                                          fontWeight: FontWeight.w600,
                                        ),
                                      ),
                                      subtitle: Text(
                                        'Tự động thêm số điện thoại vào danh sách chặn ScamShield ngay khi cuộc gọi đầu tiên có nguy cơ lừa đảo.',
                                        style: TextStyle(
                                          fontSize: 12.5,
                                          color: colors.onSurfaceVariant,
                                        ),
                                      ),
                                      value: _autoBlockOnScam,
                                      onChanged: _togglingAutoBlock
                                          ? null
                                          : _onAutoBlockChanged,
                                    ),
                                    const SizedBox(height: 12),
                                    Wrap(
                                      spacing: 6,
                                      runSpacing: 6,
                                      children: [
                                        _PermChip(
                                          label: 'Cuộc gọi',
                                          ok: phoneOk,
                                        ),
                                        _PermChip(
                                          label: 'Nhật ký',
                                          ok: callLogOk,
                                        ),
                                        _PermChip(
                                          label: 'Âm thanh',
                                          ok: audioOk,
                                        ),
                                        _PermChip(
                                          label: 'Thông báo',
                                          ok: notifOk,
                                        ),
                                        if (showCallScreeningChip)
                                          _PermChip(
                                            label: 'Chặn cuộc gọi',
                                            ok: permSnapshot
                                                .callScreeningRole
                                                .isGranted,
                                          ),
                                        _PermChip(
                                          label: 'Danh bạ',
                                          ok: _snapshot
                                              .contactsPermissionGranted,
                                        ),
                                      ],
                                    ),
                                    if (_autoBlockOnScam &&
                                        !_snapshot
                                            .contactsPermissionGranted) ...[
                                      const SizedBox(height: 10),
                                      Container(
                                        key: const Key(
                                          'call_settings_missing_contacts_warning',
                                        ),
                                        padding: const EdgeInsets.all(12),
                                        decoration: BoxDecoration(
                                          color: isDark
                                              ? const Color(0xFF3E181E)
                                              : AppTheme.errorSurface,
                                          borderRadius: BorderRadius.circular(
                                            14,
                                          ),
                                          border: Border.all(
                                            color: isDark
                                                ? const Color(0xFF6B2A30)
                                                : AppTheme.errorBorder,
                                          ),
                                        ),
                                        child: Column(
                                          crossAxisAlignment:
                                              CrossAxisAlignment.start,
                                          children: [
                                            Row(
                                              crossAxisAlignment:
                                                  CrossAxisAlignment.start,
                                              children: [
                                                Padding(
                                                  padding:
                                                      const EdgeInsets.only(
                                                        top: 1,
                                                      ),
                                                  child: Icon(
                                                    Icons.contacts_outlined,
                                                    size: 18,
                                                    color: isDark
                                                        ? const Color(
                                                            0xFFFCA5A5,
                                                          )
                                                        : AppTheme.error,
                                                  ),
                                                ),
                                                const SizedBox(width: 8),
                                                Expanded(
                                                  child: Text(
                                                    'Cần quyền Danh bạ để chặn cả cuộc gọi từ số đã lưu.',
                                                    style: TextStyle(
                                                      fontSize: 12.5,
                                                      height: 1.4,
                                                      color: isDark
                                                          ? const Color(
                                                              0xFFFCA5A5,
                                                            )
                                                          : AppTheme.error,
                                                    ),
                                                  ),
                                                ),
                                              ],
                                            ),
                                            const SizedBox(height: 8),
                                            OutlinedButton.icon(
                                              key: const Key(
                                                'call_settings_grant_contacts_button',
                                              ),
                                              onPressed:
                                                  (_togglingAutoBlock ||
                                                      _requestingContacts)
                                                  ? null
                                                  : _requestContactsPermission,
                                              style: OutlinedButton.styleFrom(
                                                foregroundColor: isDark
                                                    ? const Color(0xFFFCA5A5)
                                                    : AppTheme.error,
                                                side: BorderSide(
                                                  color: isDark
                                                      ? const Color(0xFF6B2A30)
                                                      : AppTheme.errorBorder,
                                                ),
                                                visualDensity:
                                                    VisualDensity.compact,
                                              ),
                                              icon: const Icon(
                                                Icons.contacts_outlined,
                                                size: 16,
                                              ),
                                              label: const Text(
                                                'Cấp quyền Danh bạ',
                                                style: TextStyle(
                                                  fontSize: 12.5,
                                                  fontWeight: FontWeight.w700,
                                                ),
                                              ),
                                            ),
                                          ],
                                        ),
                                      ),
                                    ],
                                    const SizedBox(height: 12),
                                    TextButton(
                                      onPressed: () async {
                                        if (!await _confirmCallRemoval(
                                              context,
                                            ) ||
                                            !mounted) {
                                          return;
                                        }
                                        await widget.gateway
                                            .clearAnalyzedCalls();
                                        await widget.onChanged();
                                        if (!context.mounted) return;
                                        Navigator.of(context).pop();
                                      },
                                      style: TextButton.styleFrom(
                                        foregroundColor: AppTheme.error,
                                      ),
                                      child: const Text(
                                        'Xóa toàn bộ lịch sử phân tích',
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}

class _PermChip extends StatelessWidget {
  const _PermChip({required this.label, required this.ok});

  final String label;
  final bool ok;

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final bg = ok
        ? (isDark ? const Color(0xFF1D3352) : const Color(0xFFEAF3FF))
        : (isDark ? const Color(0xFF3E181E) : AppTheme.errorSurface);
    final fg = ok
        ? (isDark ? const Color(0xFF9ACCFF) : AppTheme.navyMid)
        : (isDark ? const Color(0xFFFCA5A5) : AppTheme.error);

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(999),
      ),
      child: Text(
        ok ? '$label: OK' : '$label: Thiếu',
        style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: fg),
      ),
    );
  }
}
