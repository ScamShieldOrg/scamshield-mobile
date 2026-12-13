import 'dart:async';

import 'package:flutter/material.dart';

import '../../app/android_permissions.dart';
import '../../core/theme/app_theme.dart';
import 'call_analysis_channel.dart';
import 'call_analysis_models.dart';

@immutable
class CallRecordingPickerSelection {
  const CallRecordingPickerSelection({
    required this.recordId,
    this.admittedRecord,
  });

  final String recordId;
  final AnalyzedCallItem? admittedRecord;
}

Future<CallRecordingPickerSelection?> showCallRecordingPickerSheet(
  BuildContext context, {
  required CallAnalysisGateway gateway,
  required AndroidPermissionController permissionController,
  int maxItems = 20,
  int maxAgeDays = 30,
}) {
  return showModalBottomSheet<CallRecordingPickerSelection>(
    context: context,
    isScrollControlled: true,
    useSafeArea: false,
    backgroundColor: Colors.transparent,
    builder: (_) => CallRecordingPickerSheet(
      gateway: gateway,
      permissionController: permissionController,
      maxItems: maxItems,
      maxAgeDays: maxAgeDays,
    ),
  );
}

class CallRecordingPickerSheet extends StatefulWidget {
  const CallRecordingPickerSheet({
    super.key,
    required this.gateway,
    required this.permissionController,
    this.maxItems = 20,
    this.maxAgeDays = 30,
  });

  final CallAnalysisGateway gateway;
  final AndroidPermissionController permissionController;
  final int maxItems;
  final int maxAgeDays;

  @override
  State<CallRecordingPickerSheet> createState() =>
      _CallRecordingPickerSheetState();
}

class _CallRecordingPickerSheetState extends State<CallRecordingPickerSheet> {
  final _messengerKey = GlobalKey<ScaffoldMessengerState>();

  CallRecordingListResult? _result;
  List<CallRecordingCandidate> _items = const [];
  RecordingPickerFilter _filter = RecordingPickerFilter.all;
  bool _loading = true;
  bool _loadFailed = false;
  bool _requestingCallLog = false;
  String? _submittingId;

  AudioPlaybackState _playback = const AudioPlaybackState();
  bool _didStartPreview = false;
  StreamSubscription<String>? _eventSub;
  Timer? _playbackTimer;

  @override
  void initState() {
    super.initState();
    _eventSub = widget.gateway.events.listen((event) {
      if (event == 'playback_changed') {
        _syncPlaybackState();
      }
    });
    _loadRecordings();
  }

  @override
  void dispose() {
    _eventSub?.cancel();
    _playbackTimer?.cancel();
    if (_didStartPreview || _playback.isPlaying || _playback.isPaused) {
      _didStartPreview = false;
      widget.gateway.stopAudio();
    }
    super.dispose();
  }

  void _showSnackBar(String message) {
    final messenger =
        _messengerKey.currentState ?? ScaffoldMessenger.maybeOf(context);
    if (messenger == null) return;
    messenger
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(message)));
  }

  Future<void> _loadRecordings() async {
    if (!mounted) return;
    setState(() {
      _loading = true;
      _loadFailed = false;
    });
    try {
      final result = await widget.gateway.listCallRecordings(
        maxItems: widget.maxItems,
        maxAgeDays: widget.maxAgeDays,
      );
      if (!mounted) return;
      final sorted = List<CallRecordingCandidate>.from(result.items)
        ..sort((a, b) {
          final byTime = b.callTime.millisecondsSinceEpoch.compareTo(
            a.callTime.millisecondsSinceEpoch,
          );
          if (byTime != 0) return byTime;
          return b.lastModifiedMs.compareTo(a.lastModifiedMs);
        });
      setState(() {
        _result = result;
        _items = List<CallRecordingCandidate>.unmodifiable(sorted);
        _loading = false;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _loadFailed = true;
      });
    }
  }

  Future<void> _requestCallLogPermission() async {
    if (_requestingCallLog) return;
    setState(() => _requestingCallLog = true);
    try {
      await widget.permissionController.ensureScanPermissions();
      if (!mounted) return;
      await _loadRecordings();
    } finally {
      if (mounted) {
        setState(() => _requestingCallLog = false);
      }
    }
  }

  void _ensurePlaybackTimer() {
    _playbackTimer?.cancel();
    if (_playback.isPlaying) {
      _playbackTimer = Timer.periodic(
        const Duration(milliseconds: 250),
        (_) => _syncPlaybackState(),
      );
    }
  }

  Future<void> _syncPlaybackState() async {
    try {
      final state = await widget.gateway.getPlaybackState();
      if (!mounted) return;
      setState(() => _playback = state);
      _ensurePlaybackTimer();
    } catch (_) {}
  }

  Future<void> _stopPreviewIfNeeded() async {
    _playbackTimer?.cancel();
    _playbackTimer = null;
    if (_didStartPreview || _playback.isPlaying || _playback.isPaused) {
      _didStartPreview = false;
      if (mounted) {
        setState(() => _playback = const AudioPlaybackState());
      } else {
        _playback = const AudioPlaybackState();
      }
      try {
        await widget.gateway.stopAudio();
      } catch (_) {}
    }
  }

  Future<void> _togglePreview(CallRecordingCandidate item) async {
    if (_submittingId != null || !item.hasAudio) return;
    try {
      if (_playback.isActiveFor(item.id)) {
        if (_playback.isPlaying) {
          final next = await widget.gateway.pauseAudio();
          if (!mounted) return;
          setState(() => _playback = next);
          _ensurePlaybackTimer();
          return;
        }
        if (_playback.isPaused) {
          final next = await widget.gateway.resumeAudio();
          if (!mounted) return;
          setState(() => _playback = next);
          _ensurePlaybackTimer();
          return;
        }
      }

      _didStartPreview = true;
      final next = await widget.gateway.playAudio(
        recordId: item.id,
        audioUri: item.audioUri,
        filename: item.displayName,
      );
      if (!mounted) return;
      setState(() => _playback = next);
      _ensurePlaybackTimer();
      if (!next.isActiveFor(item.id) && !next.isPlaying) {
        _didStartPreview = false;
        _showSnackBar('Không thể phát thử bản ghi âm này trên thiết bị.');
      }
    } catch (_) {
      if (!mounted) return;
      _showSnackBar('Không thể phát thử bản ghi âm này trên thiết bị.');
    }
  }

  Future<void> _closeSheet([CallRecordingPickerSelection? selection]) async {
    await _stopPreviewIfNeeded();
    if (!mounted) return;
    Navigator.of(context).pop(selection);
  }

  Future<void> _selectCandidate(CallRecordingCandidate item) async {
    if (_submittingId != null) return;
    await _stopPreviewIfNeeded();
    if (!mounted) return;

    if (!item.isUnanalyzed && item.existingRecordId.isNotEmpty) {
      Navigator.of(
        context,
      ).pop(CallRecordingPickerSelection(recordId: item.existingRecordId));
      return;
    }

    setState(() => _submittingId = item.id);
    try {
      final result = await widget.gateway.analyzeSelectedRecording(item);
      if (!mounted) return;
      if (!result.ok) {
        setState(() => _submittingId = null);
        _showSnackBar(result.displayErrorMessage);
        return;
      }
      final recordId = result.recordId.isNotEmpty
          ? result.recordId
          : (result.record?.id ?? item.existingRecordId);
      Navigator.of(context).pop(
        CallRecordingPickerSelection(
          recordId: recordId,
          admittedRecord: result.record,
        ),
      );
    } catch (_) {
      if (!mounted) return;
      setState(() => _submittingId = null);
      _showSnackBar(
        'Không thể bắt đầu phân tích bản ghi âm này. Vui lòng thử lại.',
      );
    }
  }

  List<CallRecordingCandidate> get _filteredItems {
    if (_filter == RecordingPickerFilter.unanalyzed) {
      return _items.where((item) => item.isUnanalyzed).toList(growable: false);
    }
    return _items;
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final isDark = theme.brightness == Brightness.dark;
    final surfaceColor = isDark ? const Color(0xFF171F30) : Colors.white;
    final dividerColor = isDark ? const Color(0xFF233047) : AppTheme.border;
    final bottomInset = MediaQuery.paddingOf(context).bottom;
    final visibleItems = _filteredItems;
    final unanalyzedCount = _items.where((item) => item.isUnanalyzed).length;

    return DraggableScrollableSheet(
      key: const Key('call_recording_picker_sheet'),
      initialChildSize: 0.85,
      minChildSize: 0.50,
      maxChildSize: 0.92,
      expand: false,
      builder: (sheetContext, scrollController) {
        return Container(
          decoration: BoxDecoration(
            color: surfaceColor,
            borderRadius: const BorderRadius.vertical(top: Radius.circular(24)),
            boxShadow: [
              BoxShadow(
                color: Colors.black.withValues(alpha: isDark ? 0.36 : 0.12),
                blurRadius: 20,
                offset: const Offset(0, -4),
              ),
            ],
          ),
          clipBehavior: Clip.antiAlias,
          child: ScaffoldMessenger(
            key: _messengerKey,
            child: Scaffold(
              backgroundColor: Colors.transparent,
              body: CustomScrollView(
                controller: scrollController,
                physics: const AlwaysScrollableScrollPhysics(),
                slivers: [
                  SliverToBoxAdapter(
                    child: _buildHeader(
                      context,
                      isDark: isDark,
                      colors: colors,
                      dividerColor: dividerColor,
                      totalCount: _items.length,
                      unanalyzedCount: unanalyzedCount,
                    ),
                  ),
                  if (_loading)
                    const SliverFillRemaining(
                      hasScrollBody: false,
                      child: Center(
                        child: Padding(
                          padding: EdgeInsets.all(32),
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              CircularProgressIndicator(),
                              SizedBox(height: 14),
                              Text('Đang tải danh sách bản ghi âm...'),
                            ],
                          ),
                        ),
                      ),
                    )
                  else if (_loadFailed)
                    SliverFillRemaining(
                      hasScrollBody: false,
                      child: _buildErrorState(colors),
                    )
                  else if (visibleItems.isEmpty)
                    SliverFillRemaining(
                      hasScrollBody: false,
                      child: _buildEmptyState(
                        colors: colors,
                        isDark: isDark,
                        hasAnyRecordings: _items.isNotEmpty,
                      ),
                    )
                  else
                    SliverPadding(
                      padding: EdgeInsets.only(bottom: bottomInset + 24),
                      sliver: SliverList.separated(
                        itemCount: visibleItems.length,
                        separatorBuilder: (_, _) => Divider(
                          height: 1,
                          indent: 70,
                          endIndent: 16,
                          color: dividerColor,
                        ),
                        itemBuilder: (context, index) {
                          final item = visibleItems[index];
                          final isActivePlayback =
                              _playback.isActiveFor(item.id) &&
                              (_playback.isPlaying || _playback.isPaused);
                          return _RecordingPickerRow(
                            item: item,
                            playback: isActivePlayback ? _playback : null,
                            submitting: _submittingId == item.id,
                            disabled: _submittingId != null,
                            onTap: () => _selectCandidate(item),
                            onTogglePreview: () => _togglePreview(item),
                          );
                        },
                      ),
                    ),
                ],
              ),
            ),
          ),
        );
      },
    );
  }

  Widget _buildHeader(
    BuildContext context, {
    required bool isDark,
    required ColorScheme colors,
    required Color dividerColor,
    required int totalCount,
    required int unanalyzedCount,
  }) {
    final skippedCount = _result?.skippedWithoutPhoneCount ?? 0;
    final callLogGranted = _result?.callLogPermissionGranted ?? true;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Center(
          child: Container(
            margin: const EdgeInsets.only(top: 10, bottom: 8),
            width: 38,
            height: 4,
            decoration: BoxDecoration(
              color: colors.outline.withValues(alpha: 0.45),
              borderRadius: BorderRadius.circular(999),
            ),
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(18, 4, 10, 8),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text(
                      'Chọn bản ghi âm để phân tích',
                      style: TextStyle(
                        fontSize: 18,
                        fontWeight: FontWeight.w800,
                        letterSpacing: -0.3,
                      ),
                    ),
                    const SizedBox(height: 3),
                    Text(
                      'Tối đa ${widget.maxItems} bản ghi gần nhất trong ${widget.maxAgeDays} ngày qua',
                      style: TextStyle(
                        fontSize: 12.5,
                        color: colors.onSurfaceVariant,
                      ),
                    ),
                  ],
                ),
              ),
              IconButton(
                key: const Key('picker_close_button'),
                tooltip: 'Đóng',
                onPressed: _submittingId == null ? () => _closeSheet() : null,
                icon: const Icon(Icons.close_rounded, size: 22),
              ),
            ],
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(18, 2, 18, 12),
          child: Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              _PickerFilterChip(
                chipKey: const Key('picker_filter_all'),
                label: 'Tất cả',
                count: _loading ? null : totalCount,
                selected: _filter == RecordingPickerFilter.all,
                onTap: () =>
                    setState(() => _filter = RecordingPickerFilter.all),
              ),
              _PickerFilterChip(
                chipKey: const Key('picker_filter_unanalyzed'),
                label: 'Chưa phân tích',
                count: _loading ? null : unanalyzedCount,
                selected: _filter == RecordingPickerFilter.unanalyzed,
                onTap: () =>
                    setState(() => _filter = RecordingPickerFilter.unanalyzed),
              ),
            ],
          ),
        ),
        if (!_loading && skippedCount > 0)
          Padding(
            padding: const EdgeInsets.fromLTRB(18, 0, 18, 12),
            child: _SkippedRecordingsNotice(
              skippedCount: skippedCount,
              callLogPermissionGranted: callLogGranted,
              requesting: _requestingCallLog,
              onRequestPermission: _requestCallLogPermission,
            ),
          ),
        Divider(height: 1, color: dividerColor),
      ],
    );
  }

  Widget _buildErrorState(ColorScheme colors) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 28, vertical: 36),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              Icons.error_outline_rounded,
              size: 42,
              color: colors.onSurfaceVariant,
            ),
            const SizedBox(height: 12),
            const Text(
              'Không thể đọc danh sách bản ghi âm',
              textAlign: TextAlign.center,
              style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700),
            ),
            const SizedBox(height: 6),
            Text(
              'Vui lòng kiểm tra quyền truy cập âm thanh và thử tải lại.',
              textAlign: TextAlign.center,
              style: TextStyle(fontSize: 13.5, color: colors.onSurfaceVariant),
            ),
            const SizedBox(height: 16),
            OutlinedButton(
              onPressed: _loadRecordings,
              child: const Text('Thử lại'),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildEmptyState({
    required ColorScheme colors,
    required bool isDark,
    required bool hasAnyRecordings,
  }) {
    final isFiltered =
        hasAnyRecordings && _filter == RecordingPickerFilter.unanalyzed;
    return Center(
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 28, vertical: 36),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              isFiltered
                  ? Icons.library_music_outlined
                  : Icons.audio_file_outlined,
              size: 44,
              color: isFiltered
                  ? (isDark ? const Color(0xFF9ACCFF) : AppTheme.blue)
                  : colors.onSurfaceVariant,
            ),
            const SizedBox(height: 12),
            Text(
              isFiltered
                  ? 'Tất cả bản ghi âm đã được phân tích'
                  : 'Chưa tìm thấy bản ghi âm cuộc gọi',
              textAlign: TextAlign.center,
              style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700),
            ),
            const SizedBox(height: 6),
            Text(
              isFiltered
                  ? 'Chuyển sang mục Tất cả để mở lại kết quả phân tích của các cuộc gọi trước đó.'
                  : 'Các bản ghi âm cuộc gọi trong ${widget.maxAgeDays} ngày qua sẽ hiển thị tại đây để bạn chọn phân tích.',
              textAlign: TextAlign.center,
              style: TextStyle(
                fontSize: 13.5,
                height: 1.4,
                color: colors.onSurfaceVariant,
              ),
            ),
            if (isFiltered) ...[
              const SizedBox(height: 16),
              OutlinedButton(
                onPressed: () =>
                    setState(() => _filter = RecordingPickerFilter.all),
                child: const Text('Xem tất cả'),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class _PickerFilterChip extends StatelessWidget {
  const _PickerFilterChip({
    required this.chipKey,
    required this.label,
    required this.count,
    required this.selected,
    required this.onTap,
  });

  final Key chipKey;
  final String label;
  final int? count;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final colors = Theme.of(context).colorScheme;

    final bg = selected
        ? (isDark ? const Color(0xFF223859) : AppTheme.navy)
        : (isDark ? const Color(0xFF1E293E) : AppTheme.muted);
    final fg = selected
        ? (isDark ? const Color(0xFFEAF1FF) : Colors.white)
        : colors.onSurfaceVariant;
    final countBg = selected
        ? (isDark
              ? Colors.white.withValues(alpha: 0.14)
              : Colors.white.withValues(alpha: 0.18))
        : (isDark
              ? Colors.white.withValues(alpha: 0.08)
              : AppTheme.navy.withValues(alpha: 0.08));

    return Material(
      color: bg,
      borderRadius: BorderRadius.circular(999),
      child: InkWell(
        key: chipKey,
        onTap: onTap,
        borderRadius: BorderRadius.circular(999),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                label,
                style: TextStyle(
                  fontSize: 13,
                  fontWeight: selected ? FontWeight.w700 : FontWeight.w600,
                  color: fg,
                ),
              ),
              if (count != null) ...[
                const SizedBox(width: 6),
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 6.5,
                    vertical: 1.5,
                  ),
                  decoration: BoxDecoration(
                    color: countBg,
                    borderRadius: BorderRadius.circular(999),
                  ),
                  child: Text(
                    '$count',
                    style: TextStyle(
                      fontSize: 11.5,
                      fontWeight: FontWeight.w700,
                      color: fg,
                      fontFeatures: const [FontFeature.tabularFigures()],
                    ),
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

class _SkippedRecordingsNotice extends StatelessWidget {
  const _SkippedRecordingsNotice({
    required this.skippedCount,
    required this.callLogPermissionGranted,
    required this.requesting,
    required this.onRequestPermission,
  });

  final int skippedCount;
  final bool callLogPermissionGranted;
  final bool requesting;
  final VoidCallback onRequestPermission;

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final bg = !callLogPermissionGranted
        ? (isDark ? const Color(0xFF3A2B16) : const Color(0xFFFFFBEB))
        : (isDark ? const Color(0xFF1F2E47) : const Color(0xFFEFF4FA));
    final border = !callLogPermissionGranted
        ? (isDark ? const Color(0xFF6B4E23) : const Color(0xFFFDE68A))
        : (isDark ? const Color(0xFF2F4366) : const Color(0xFFD5E3F5));
    final fg = !callLogPermissionGranted
        ? (isDark ? const Color(0xFFFCD34D) : const Color(0xFF92400E))
        : (isDark ? const Color(0xFF9ACCFF) : AppTheme.navyMid);

    final text = !callLogPermissionGranted
        ? 'Đã bỏ qua $skippedCount bản ghi âm chưa rõ số điện thoại do thiếu quyền Nhật ký cuộc gọi.'
        : 'Đã ẩn $skippedCount bản ghi âm không gắn được với số điện thoại.';

    return Container(
      key: const Key('picker_skipped_without_phone_notice'),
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
            child: Icon(
              !callLogPermissionGranted
                  ? Icons.history_toggle_off_rounded
                  : Icons.info_outline_rounded,
              size: 18,
              color: fg,
            ),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  text,
                  style: TextStyle(fontSize: 12.5, height: 1.4, color: fg),
                ),
                if (!callLogPermissionGranted) ...[
                  const SizedBox(height: 8),
                  FilledButton.tonal(
                    key: const Key('picker_grant_call_log_button'),
                    onPressed: requesting ? null : onRequestPermission,
                    style: FilledButton.styleFrom(
                      backgroundColor: isDark
                          ? const Color(0xFF223859)
                          : AppTheme.navy,
                      foregroundColor: isDark
                          ? const Color(0xFFEAF1FF)
                          : Colors.white,
                      visualDensity: VisualDensity.compact,
                      padding: const EdgeInsets.symmetric(
                        horizontal: 12,
                        vertical: 6,
                      ),
                    ),
                    child: Text(
                      requesting ? 'Đang kiểm tra...' : 'Cấp quyền Nhật ký',
                      style: const TextStyle(
                        fontSize: 12.5,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _RecordingPickerRow extends StatelessWidget {
  const _RecordingPickerRow({
    required this.item,
    required this.playback,
    required this.submitting,
    required this.disabled,
    required this.onTap,
    required this.onTogglePreview,
  });

  final CallRecordingCandidate item;
  final AudioPlaybackState? playback;
  final bool submitting;
  final bool disabled;
  final VoidCallback onTap;
  final VoidCallback onTogglePreview;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final isDark = theme.brightness == Brightness.dark;
    final isOutgoing = item.direction == CallDirection.outgoing;
    final isPlaying = playback?.isPlaying == true;
    final isPreviewActive = playback != null;

    final avatarBg = item.isScamRisk
        ? (isDark ? const Color(0xFF3E181E) : AppTheme.errorSurface)
        : (isDark ? const Color(0xFF22304A) : const Color(0xFFE7EDF7));
    final avatarFg = item.isScamRisk
        ? (isDark ? const Color(0xFFFCA5A5) : AppTheme.error)
        : (isDark ? const Color(0xFF9ACCFF) : AppTheme.navyMid);
    final titleColor = item.isScamRisk
        ? (isDark ? const Color(0xFFFCA5A5) : AppTheme.error)
        : colors.onSurface;

    final totalMs = (playback != null && playback!.durationMs > 0)
        ? playback!.durationMs
        : item.durationSec * 1000;
    final positionMs = playback?.positionMs ?? 0;
    final clampedPosMs = totalMs > 0
        ? positionMs.clamp(0, totalMs)
        : positionMs;
    final progress = totalMs > 0
        ? (clampedPosMs / totalMs).clamp(0.0, 1.0)
        : 0.0;

    return InkWell(
      key: Key('picker_recording_row_${item.id}'),
      onTap: disabled ? null : onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.center,
          children: [
            CircleAvatar(
              radius: 20,
              backgroundColor: avatarBg,
              foregroundColor: avatarFg,
              child: Icon(
                item.isScamRisk
                    ? Icons.gpp_bad_outlined
                    : (isOutgoing
                          ? Icons.call_made_rounded
                          : Icons.call_received_rounded),
                size: 20,
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    item.displayTitle,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 15.5,
                      fontWeight: FontWeight.w700,
                      color: titleColor,
                      fontFeatures: const [FontFeature.tabularFigures()],
                    ),
                  ),
                  if (item.hasContactName && item.callNumber.isNotEmpty) ...[
                    const SizedBox(height: 1),
                    Text(
                      item.formattedPhoneNumber,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 12.5,
                        color: colors.onSurfaceVariant,
                        fontFeatures: const [FontFeature.tabularFigures()],
                      ),
                    ),
                  ],
                  const SizedBox(height: 3),
                  Text(
                    '${item.directionLabel} · ${formatCallDuration(item.durationSec)} · ${formatCallListTime(item.callTime)}',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 12.5,
                      color: colors.onSurfaceVariant,
                      fontFeatures: const [FontFeature.tabularFigures()],
                    ),
                  ),
                  const SizedBox(height: 6),
                  Wrap(
                    spacing: 6,
                    runSpacing: 4,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      _PickerStatusBadge(item: item, submitting: submitting),
                    ],
                  ),
                  if (isPreviewActive) ...[
                    const SizedBox(height: 8),
                    Row(
                      children: [
                        Text(
                          '${formatAudioClock(clampedPosMs)} / ${formatAudioClock(totalMs)}',
                          style: TextStyle(
                            fontSize: 11.5,
                            fontWeight: FontWeight.w600,
                            color: isDark
                                ? const Color(0xFF9ACCFF)
                                : AppTheme.blue,
                            fontFeatures: const [FontFeature.tabularFigures()],
                          ),
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: ClipRRect(
                            borderRadius: BorderRadius.circular(999),
                            child: LinearProgressIndicator(
                              value: progress,
                              minHeight: 3,
                              backgroundColor: isDark
                                  ? const Color(0xFF233047)
                                  : const Color(0xFFE2E8F0),
                              valueColor: AlwaysStoppedAnimation<Color>(
                                isDark
                                    ? const Color(0xFF9ACCFF)
                                    : AppTheme.blue,
                              ),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ],
                ],
              ),
            ),
            const SizedBox(width: 8),
            IconButton.filledTonal(
              key: Key('picker_preview_${item.id}'),
              tooltip: isPlaying ? 'Tạm dừng nghe thử' : 'Nghe thử bản ghi âm',
              onPressed: (disabled || !item.hasAudio) ? null : onTogglePreview,
              style: IconButton.styleFrom(
                backgroundColor: isPreviewActive
                    ? (isDark
                          ? const Color(0xFF223859)
                          : const Color(0xFFDCEBFF))
                    : (isDark ? const Color(0xFF1F2B42) : AppTheme.muted),
                foregroundColor: isPreviewActive
                    ? (isDark ? const Color(0xFF9ACCFF) : AppTheme.blue)
                    : (isDark ? const Color(0xFFAFBDD3) : AppTheme.navyMid),
              ),
              icon: Icon(
                isPlaying ? Icons.pause_rounded : Icons.play_arrow_rounded,
                size: 20,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _PickerStatusBadge extends StatelessWidget {
  const _PickerStatusBadge({required this.item, required this.submitting});

  final CallRecordingCandidate item;
  final bool submitting;

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final colors = Theme.of(context).colorScheme;

    late final String label;
    late final Color bg;
    late final Color fg;
    var showSpinner = false;

    if (submitting) {
      label = 'Đang bắt đầu phân tích...';
      bg = isDark ? const Color(0xFF1F3250) : const Color(0xFFEAF3FF);
      fg = isDark ? const Color(0xFF9ACCFF) : AppTheme.blue;
      showSpinner = true;
    } else {
      switch (item.analysisState) {
        case RecordingAnalysisState.unanalyzed:
          label = 'Chưa phân tích';
          bg = isDark ? const Color(0xFF232D40) : AppTheme.muted;
          fg = isDark ? const Color(0xFFCBD5E1) : AppTheme.navyLight;
        case RecordingAnalysisState.analyzing:
          label = 'Đang phân tích';
          bg = isDark ? const Color(0xFF1F3250) : const Color(0xFFEAF3FF);
          fg = isDark ? const Color(0xFF9ACCFF) : AppTheme.blue;
          showSpinner = true;
        case RecordingAnalysisState.failed:
          label = 'Lỗi phân tích';
          bg = isDark ? const Color(0xFF3E2A14) : const Color(0xFFFFFBEB);
          fg = isDark ? const Color(0xFFFCD34D) : const Color(0xFFB45309);
        case RecordingAnalysisState.completed:
          if (item.verdict == CallVerdict.scamRisk) {
            label = 'Nguy cơ lừa đảo';
            bg = isDark ? const Color(0xFF3E181E) : AppTheme.errorSurface;
            fg = isDark ? const Color(0xFFFCA5A5) : AppTheme.error;
          } else if (item.verdict == CallVerdict.lowRisk) {
            label = 'Đã phân tích · An toàn';
            bg = isDark ? const Color(0xFF1D3352) : const Color(0xFFEAF3FF);
            fg = isDark ? const Color(0xFF9ACCFF) : AppTheme.navyMid;
          } else {
            label = 'Đã phân tích · Chưa rõ';
            bg = isDark ? const Color(0xFF232D40) : AppTheme.muted;
            fg = colors.onSurfaceVariant;
          }
      }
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
          Flexible(
            child: Text(
              label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 11.5,
                fontWeight: FontWeight.w700,
                color: fg,
                fontFeatures: const [FontFeature.tabularFigures()],
              ),
            ),
          ),
        ],
      ),
    );
  }
}
