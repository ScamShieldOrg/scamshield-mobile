import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import '../../core/config/api_config.dart';
import '../../core/theme/app_theme.dart';
import '../shared/guest_menu.dart';
import '../shared/scamshield_navigation.dart';
import 'call_analysis_channel.dart';
import 'call_analysis_detail_screen.dart';
import 'call_analysis_models.dart';

class CallAnalysisScreen extends StatefulWidget {
  const CallAnalysisScreen({
    super.key,
    this.accessToken,
    this.onSignOut,
    this.onLightModeChanged,
    this.gateway = const MethodChannelCallAnalysisGateway(),
  });

  final String? accessToken;
  final VoidCallback? onSignOut;
  final ValueChanged<bool>? onLightModeChanged;
  final CallAnalysisGateway gateway;

  @override
  State<CallAnalysisScreen> createState() => _CallAnalysisScreenState();
}

class _CallAnalysisScreenState extends State<CallAnalysisScreen>
    with WidgetsBindingObserver {
  final _searchController = TextEditingController();

  CallAnalysisSnapshot? _snapshot;
  CallFilterTab _filter = CallFilterTab.all;
  String _searchQuery = '';
  bool _loading = true;

  StreamSubscription<String>? _eventSub;
  Timer? _analyzingPollTimer;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    String? configuredApiBase;
    try {
      configuredApiBase = ApiConfig.baseUrl;
    } catch (_) {}
    if ((widget.accessToken != null && widget.accessToken!.isNotEmpty) ||
        configuredApiBase != null) {
      widget.gateway.setAuthToken(
        widget.accessToken,
        apiBaseUrl: configuredApiBase,
      );
    }
    _refresh();
    _eventSub = widget.gateway.events.listen((event) {
      if (event == 'records_changed') {
        _refresh(showLoader: false);
      }
    });
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      _refresh(showLoader: false);
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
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
    } catch (_) {
      if (mounted) setState(() => _loading = false);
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
    final blacklisted =
        _snapshot?.isNumberBlacklisted(item.callNumber) ?? false;
    final screeningRoleHeld = _snapshot?.callScreeningRoleHeld ?? false;
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => CallAnalysisDetailScreen(
          initialRecord: item,
          gateway: widget.gateway,
          initialBlacklisted: blacklisted,
          initialCallScreeningRoleHeld: screeningRoleHeld,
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

  Future<void> _requestPermissions() async {
    await widget.gateway.requestPermissions();
    await Future<void>.delayed(const Duration(milliseconds: 500));
    await _refresh(showLoader: false);
  }

  Future<void> _scanLatestNow() async {
    await widget.gateway.scanLatestNow();
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        const SnackBar(
          content: Text('Đang quét bản ghi âm cuộc gọi mới nhất...'),
        ),
      );
    await Future<void>.delayed(const Duration(milliseconds: 800));
    await _refresh(showLoader: false);
  }

  void _openSettingsSheet() {
    final current = _snapshot;
    if (current == null) return;
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (sheetContext) => _CallAnalysisSettingsSheet(
        initialSnapshot: current,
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
    final snapshot = _snapshot;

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
      body: SafeArea(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 10, 16, 0),
              child: Row(
                children: [
                  Expanded(
                    child: _SegmentedFilterPill(
                      selected: _filter,
                      onSelected: (next) => setState(() => _filter = next),
                    ),
                  ),
                  const SizedBox(width: 10),
                  IconButton.filledTonal(
                    key: const Key('call_analysis_settings_button'),
                    tooltip: 'Cài đặt phân tích cuộc gọi',
                    onPressed: _openSettingsSheet,
                    icon: const Icon(Icons.tune_rounded, size: 20),
                  ),
                ],
              ),
            ),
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
              child: TextField(
                key: const Key('call_analysis_search_field'),
                controller: _searchController,
                onChanged: (value) => setState(() => _searchQuery = value),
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
            if (snapshot != null && !snapshot.hasAllPermissions)
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 0, 16, 10),
                child: _MissingPermissionBanner(
                  onGrant: _requestPermissions,
                ),
              ),
            Expanded(
              child: _loading
                  ? const Center(child: CircularProgressIndicator())
                  : RefreshIndicator(
                      onRefresh: () => _refresh(showLoader: false),
                      child: calls.isEmpty
                          ? _buildEmptyState(context)
                          : ListView.separated(
                              physics: const AlwaysScrollableScrollPhysics(),
                              padding: const EdgeInsets.only(bottom: 24),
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
      padding: const EdgeInsets.symmetric(horizontal: 28, vertical: 56),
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
              : 'Cuộc gọi không ghi âm sẽ không hiển thị tại đây. Khi máy lưu file ghi âm sau cuộc gọi, hệ thống tự động phân tích và cập nhật trạng thái.',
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
                    setState(() {
                      _filter = CallFilterTab.all;
                      _searchQuery = '';
                    });
                  },
                  child: const Text('Xóa bộ lọc'),
                )
              : FilledButton.icon(
                  onPressed: _scanLatestNow,
                  icon: const Icon(Icons.manage_search_rounded, size: 18),
                  label: const Text('Quét bản ghi âm mới nhất'),
                ),
        ),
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
          buildTab(CallFilterTab.analyzing, 'Đang xử lý'),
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
                item.isScamRisk
                    ? Icons.gpp_bad_outlined
                    : Icons.person_rounded,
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
      label = pct > 0 ? 'Đang phân tích $pct%' : 'Đang phân tích';
      bg = isDark ? const Color(0xFF1F3250) : const Color(0xFFEAF3FF);
      fg = isDark ? const Color(0xFF9ACCFF) : AppTheme.blue;
      showSpinner = true;
    } else if (item.isFailed) {
      label = 'Lỗi phân tích';
      bg = isDark ? const Color(0xFF3E2A14) : const Color(0xFFFFFBEB);
      fg = isDark ? const Color(0xFFFCD34D) : const Color(0xFFB45309);
    } else if (item.verdict == CallVerdict.scamRisk) {
      label = 'Nguy cơ lừa đảo';
      bg = isDark ? const Color(0xFF3E181E) : AppTheme.errorSurface;
      fg = isDark ? const Color(0xFFFCA5A5) : AppTheme.error;
    } else if (item.verdict == CallVerdict.lowRisk) {
      label = 'Đã phân tích · An toàn';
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

class _MissingPermissionBanner extends StatelessWidget {
  const _MissingPermissionBanner({required this.onGrant});

  final VoidCallback onGrant;

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return Container(
      padding: const EdgeInsets.fromLTRB(12, 10, 10, 10),
      decoration: BoxDecoration(
        color: isDark ? const Color(0xFF2C2415) : const Color(0xFFFFFBEB),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(
          color: isDark ? const Color(0xFF5A451E) : const Color(0xFFFDE68A),
        ),
      ),
      child: Row(
        children: [
          Icon(
            Icons.shield_outlined,
            size: 20,
            color: isDark ? const Color(0xFFFCD34D) : const Color(0xFFB45309),
          ),
          const SizedBox(width: 10),
          const Expanded(
            child: Text(
              'Cần quyền Cuộc gọi và Âm thanh để tự động quét file ghi âm.',
              style: TextStyle(fontSize: 12.5, height: 1.3),
            ),
          ),
          const SizedBox(width: 6),
          TextButton(
            onPressed: onGrant,
            child: const Text('Cấp quyền'),
          ),
        ],
      ),
    );
  }
}

class _CallAnalysisSettingsSheet extends StatefulWidget {
  const _CallAnalysisSettingsSheet({
    required this.initialSnapshot,
    required this.gateway,
    required this.onChanged,
  });

  final CallAnalysisSnapshot initialSnapshot;
  final CallAnalysisGateway gateway;
  final Future<void> Function() onChanged;

  @override
  State<_CallAnalysisSettingsSheet> createState() =>
      _CallAnalysisSettingsSheetState();
}

class _CallAnalysisSettingsSheetState
    extends State<_CallAnalysisSettingsSheet> {
  late bool _autoSync;
  late final TextEditingController _urlController;
  late CallAnalysisSnapshot _snapshot;

  @override
  void initState() {
    super.initState();
    _snapshot = widget.initialSnapshot;
    _autoSync = _snapshot.autoSyncEnabled;
    _urlController = TextEditingController(text: _snapshot.apiBaseUrl);
  }

  @override
  void dispose() {
    _urlController.dispose();
    super.dispose();
  }

  String _folderLabel() {
    if (_snapshot.recordingTreeUri.isEmpty) {
      return 'Tự động (MediaStore)';
    }
    final decoded = Uri.decodeFull(_snapshot.recordingTreeUri);
    final idx = decoded.lastIndexOf(':');
    return idx >= 0 ? decoded.substring(idx + 1) : decoded;
  }

  Future<void> _reloadLocal() async {
    final fresh = await widget.gateway.getStatus();
    await widget.onChanged();
    if (!mounted) return;
    setState(() {
      _snapshot = fresh;
      _autoSync = fresh.autoSyncEnabled;
      _urlController.text = fresh.apiBaseUrl;
    });
  }

  Future<void> _save() async {
    await widget.gateway.saveConfig(
      autoSyncEnabled: _autoSync,
      apiBaseUrl: _urlController.text.trim(),
    );
    await _reloadLocal();
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text('Đã lưu cài đặt phân tích cuộc gọi.')),
    );
  }

  @override
  Widget build(BuildContext context) {
    final bottomInset = MediaQuery.of(context).viewInsets.bottom;
    final colors = Theme.of(context).colorScheme;

    return Padding(
      padding: EdgeInsets.fromLTRB(18, 0, 18, 22 + bottomInset),
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const Text(
              'Cài đặt phân tích cuộc gọi',
              style: TextStyle(fontSize: 18, fontWeight: FontWeight.w800),
            ),
            const SizedBox(height: 10),
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text(
                'Tự động phân tích sau khi cúp máy',
                style: TextStyle(fontWeight: FontWeight.w600),
              ),
              subtitle: const Text(
                'Tự quét file ghi âm của máy và phân tích ngay khi kết thúc cuộc gọi.',
              ),
              value: _autoSync,
              onChanged: (value) {
                setState(() => _autoSync = value);
                _save();
              },
            ),
            const SizedBox(height: 8),
            Wrap(
              spacing: 6,
              runSpacing: 6,
              children: [
                _PermChip(label: 'Cuộc gọi', ok: _snapshot.phoneStateGranted),
                _PermChip(label: 'Nhật ký', ok: _snapshot.callLogGranted),
                _PermChip(label: 'Âm thanh', ok: _snapshot.audioGranted),
                _PermChip(label: 'Thông báo', ok: _snapshot.notificationGranted),
              ],
            ),
            const SizedBox(height: 12),
            Row(
              children: [
                Expanded(
                  child: OutlinedButton(
                    onPressed: () async {
                      await widget.gateway.requestPermissions();
                      await Future<void>.delayed(
                        const Duration(milliseconds: 500),
                      );
                      await _reloadLocal();
                    },
                    child: const Text('Xin quyền'),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: OutlinedButton(
                    onPressed: () async {
                      await widget.gateway.pickRecordingFolder();
                      await _reloadLocal();
                    },
                    child: const Text('Chọn thư mục'),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 8),
            Text(
              'Nguồn ghi âm: ${_folderLabel()}',
              style: TextStyle(fontSize: 12.5, color: colors.onSurfaceVariant),
            ),
            if (kDebugMode) ...[
              const SizedBox(height: 12),
              Row(
                children: [
                  Expanded(
                    child: TextField(
                      controller: _urlController,
                      decoration: const InputDecoration(
                        labelText: 'URL Core Backend (ScamShield)',
                        isDense: true,
                        border: OutlineInputBorder(),
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  FilledButton(onPressed: _save, child: const Text('Lưu')),
                ],
              ),
            ],
            const SizedBox(height: 12),
            Row(
              children: [
                Expanded(
                  child: FilledButton.tonalIcon(
                    onPressed: () async {
                      await widget.gateway.saveConfig(
                        autoSyncEnabled: _autoSync,
                        apiBaseUrl: _urlController.text.trim(),
                      );
                      await widget.gateway.scanLatestNow();
                      await widget.onChanged();
                      if (!context.mounted) return;
                      Navigator.of(context).pop();
                    },
                    icon: const Icon(Icons.manage_search_rounded, size: 18),
                    label: const Text('Quét file mới nhất'),
                  ),
                ),
              ],
            ),
            if (_snapshot.lastScanStatus.isNotEmpty) ...[
              const SizedBox(height: 10),
              Text(
                'Trạng thái gần nhất: ${_snapshot.lastScanStatus}',
                style: TextStyle(fontSize: 12, color: colors.onSurfaceVariant),
              ),
            ],
            const SizedBox(height: 8),
            TextButton(
              onPressed: () async {
                await widget.gateway.clearAnalyzedCalls();
                await widget.onChanged();
                if (!context.mounted) return;
                Navigator.of(context).pop();
              },
              style: TextButton.styleFrom(foregroundColor: AppTheme.error),
              child: const Text('Xóa toàn bộ lịch sử phân tích'),
            ),
          ],
        ),
      ),
    );
  }
}

class _PermChip extends StatelessWidget {
  const _PermChip({required this.label, required this.ok});

  final String label;
  final bool ok;

  @override
  Widget build(BuildContext context) {
    final verified = AppTheme.verifiedColors(Theme.of(context).brightness);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
      decoration: BoxDecoration(
        color: ok ? verified.background : AppTheme.errorSurface,
        borderRadius: BorderRadius.circular(999),
      ),
      child: Text(
        ok ? '$label: OK' : '$label: Thiếu',
        style: TextStyle(
          fontSize: 12,
          fontWeight: FontWeight.w600,
          color: ok ? verified.foreground : AppTheme.error,
        ),
      ),
    );
  }
}
