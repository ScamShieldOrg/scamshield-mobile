import 'dart:async';

import 'package:flutter/material.dart';

import '../../core/theme/app_theme.dart';
import 'sms_analysis_channel.dart';
import 'sms_analysis_detail_screen.dart';
import 'sms_analysis_models.dart';
import 'sms_native_block_banner.dart';
import 'sms_status_badge.dart';

class SmsSenderThreadScreen extends StatefulWidget {
  const SmsSenderThreadScreen({
    super.key,
    required this.sender,
    required this.gateway,
    this.accessToken,
    this.onSignOut,
    this.onLightModeChanged,
  });

  final WatchedSmsSenderSummary sender;
  final SmsAnalysisGateway gateway;
  final String? accessToken;
  final VoidCallback? onSignOut;
  final ValueChanged<bool>? onLightModeChanged;

  @override
  State<SmsSenderThreadScreen> createState() => _SmsSenderThreadScreenState();
}

class _SmsSenderThreadScreenState extends State<SmsSenderThreadScreen>
    with WidgetsBindingObserver {
  List<AnalyzedSmsItem> _messages = const [];
  bool _loading = true;
  bool _unwatching = false;
  bool _openingNativeBlock = false;

  StreamSubscription<String>? _eventSub;
  Timer? _analyzingPollTimer;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _loadMessages();
    _eventSub = widget.gateway.events.listen((event) {
      if (event == 'records_changed') {
        _loadMessages(showLoader: false);
      }
    });
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      _loadMessages(showLoader: false);
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _eventSub?.cancel();
    _analyzingPollTimer?.cancel();
    super.dispose();
  }

  void _syncAnalyzingPoll() {
    _analyzingPollTimer?.cancel();
    if (_messages.any((msg) => msg.isAnalyzing)) {
      _analyzingPollTimer = Timer.periodic(
        const Duration(seconds: 2),
        (_) => _loadMessages(showLoader: false),
      );
    }
  }

  Future<void> _loadMessages({bool showLoader = true}) async {
    if (showLoader && mounted) {
      setState(() => _loading = true);
    }
    try {
      final fetched = await widget.gateway.getMessagesForSender(
        widget.sender.canonicalSender,
      );
      if (!mounted) return;
      final sorted = List<AnalyzedSmsItem>.from(fetched)
        ..sort((a, b) {
          final byTime = a.receivedAtMs.compareTo(b.receivedAtMs);
          if (byTime != 0) return byTime;
          return a.id.compareTo(b.id);
        });
      setState(() {
        _messages = List<AnalyzedSmsItem>.unmodifiable(sorted);
        _loading = false;
      });
      _syncAnalyzingPoll();
    } catch (_) {
      if (mounted) {
        setState(() => _loading = false);
      }
    }
  }

  Future<void> _openMessageDetail(AnalyzedSmsItem item) async {
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => SmsAnalysisDetailScreen(
          initialRecord: item,
          gateway: widget.gateway,
          accessToken: widget.accessToken,
          onSignOut: widget.onSignOut,
          onLightModeChanged: widget.onLightModeChanged,
        ),
      ),
    );
    if (mounted) {
      await _loadMessages(showLoader: false);
    }
  }

  Future<void> _openNativeSmsBlock() async {
    if (_openingNativeBlock) return;
    final target = widget.sender.rawSender.trim().isNotEmpty
        ? widget.sender.rawSender.trim()
        : widget.sender.canonicalSender.trim();
    if (target.isEmpty) {
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(
          const SnackBar(content: Text(kSmsNativeBlockUnavailableMessage)),
        );
      return;
    }
    setState(() => _openingNativeBlock = true);
    var opened = false;
    try {
      opened = await widget.gateway.openNativeSmsBlock(target);
    } catch (_) {
      opened = false;
    } finally {
      if (mounted) {
        setState(() => _openingNativeBlock = false);
      }
    }
    if (!mounted || opened) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        const SnackBar(content: Text(kSmsNativeBlockUnavailableMessage)),
      );
  }

  Future<void> _confirmUnwatch() async {
    if (_unwatching) return;
    final isZalo = widget.sender.isZalo;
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
                ? 'Nếu đang đồng bộ tin nhắn, kết quả cũng sẽ bị xóa trên cloud và các thiết bị khác. Xóa lịch sử Zalo từ ${widget.sender.displaySender}.'
                : 'ScamShield sẽ dừng tự động phân tích tin nhắn mới và giữ lịch sử phân tích của ${widget.sender.displaySender}.',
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
    if (confirmed != true || !mounted) return;

    setState(() => _unwatching = true);
    try {
      final removed = await widget.gateway.removeWatchedSender(
        widget.sender.canonicalSender,
      );
      if (!mounted) return;
      if (!removed) {
        ScaffoldMessenger.of(context)
          ..hideCurrentSnackBar()
          ..showSnackBar(
            SnackBar(
              content: Text(
                isZalo
                    ? 'Không thể xóa lịch sử Zalo này. Vui lòng thử lại.'
                    : 'Không thể bỏ theo dõi đầu số này. Vui lòng thử lại.',
              ),
            ),
          );
        return;
      }
      Navigator.of(context).pop(true);
    } catch (_) {
      if (!mounted) return;
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(
          SnackBar(
            content: Text(
              isZalo
                  ? 'Không thể xóa lịch sử Zalo này. Vui lòng thử lại.'
                  : 'Không thể bỏ theo dõi đầu số này. Vui lòng thử lại.',
            ),
          ),
        );
    } finally {
      if (mounted) {
        setState(() => _unwatching = false);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final isDark = theme.brightness == Brightness.dark;
    final isZalo = widget.sender.isZalo;
    final secondary = isZalo
        ? 'Zalo · Tin nhắn đã phân tích'
        : widget.sender.secondarySenderLabel;

    return Scaffold(
      appBar: AppBar(
        titleSpacing: 0,
        title: Row(
          children: [
            SmsSenderAvatar(
              displaySender: widget.sender.displaySender,
              isScamRisk: _messages.any((m) => m.isScamRisk),
              radius: 18,
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Row(
                    children: [
                      Flexible(
                        child: Text(
                          widget.sender.displaySender,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            fontSize: 16,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ),
                      if (isZalo) ...[
                        const SizedBox(width: 6),
                        Container(
                          key: const Key('sms_thread_zalo_badge'),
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
                  if (secondary != null)
                    Text(
                      secondary,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 12,
                        color: colors.onSurfaceVariant,
                      ),
                    ),
                ],
              ),
            ),
          ],
        ),
        actions: [
          if (widget.sender.isWatched || isZalo)
            IconButton(
              key: const Key('sms_thread_unwatch_button'),
              tooltip: isZalo ? 'Xóa lịch sử Zalo' : 'Bỏ theo dõi đầu số này',
              onPressed: _unwatching ? null : _confirmUnwatch,
              icon: Icon(
                isZalo
                    ? Icons.delete_outline_rounded
                    : Icons.notifications_off_outlined,
              ),
            ),
        ],
      ),
      body: SafeArea(
        child: _loading
            ? const Center(child: CircularProgressIndicator())
            : RefreshIndicator(
                onRefresh: () => _loadMessages(showLoader: false),
                child: _messages.isEmpty
                    ? _buildEmptyState(context)
                    : Builder(
                        builder: (context) {
                          final showNativeBlockBanner =
                              !isZalo && _messages.any((m) => m.isScamRisk);
                          final headerOffset = showNativeBlockBanner ? 1 : 0;
                          return ListView.builder(
                            physics: const AlwaysScrollableScrollPhysics(),
                            padding: const EdgeInsets.fromLTRB(16, 12, 16, 28),
                            itemCount: _messages.length + headerOffset,
                            itemBuilder: (context, rawIndex) {
                              if (showNativeBlockBanner && rawIndex == 0) {
                                return Padding(
                                  padding: const EdgeInsets.only(bottom: 10),
                                  child: SmsNativeBlockBanner(
                                    buttonKey: const Key(
                                      'sms_thread_native_block_button',
                                    ),
                                    busy: _openingNativeBlock,
                                    onBlockPressed: _openNativeSmsBlock,
                                  ),
                                );
                              }
                              final index = rawIndex - headerOffset;
                              final item = _messages[index];
                              final prevAt = index > 0
                                  ? _messages[index - 1].receivedAt
                                  : null;
                              final showHeader = shouldShowThreadTimeHeader(
                                prevAt,
                                item.receivedAt,
                              );
                              return Column(
                                crossAxisAlignment: CrossAxisAlignment.stretch,
                                children: [
                                  if (showHeader)
                                    Padding(
                                      padding: EdgeInsets.only(
                                        top: index == 0 ? 4 : 16,
                                        bottom: 10,
                                      ),
                                      child: Center(
                                        child: Text(
                                          formatSmsThreadHeaderTime(
                                            item.receivedAt,
                                          ),
                                          style: TextStyle(
                                            fontSize: 12,
                                            fontWeight: FontWeight.w600,
                                            color: colors.onSurfaceVariant,
                                            fontFeatures: const [
                                              FontFeature.tabularFigures(),
                                            ],
                                          ),
                                        ),
                                      ),
                                    )
                                  else
                                    const SizedBox(height: 10),
                                  _SmsTimelineBubble(
                                    item: item,
                                    onTap: () => _openMessageDetail(item),
                                  ),
                                ],
                              );
                            },
                          );
                        },
                      ),
              ),
      ),
    );
  }

  Widget _buildEmptyState(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return ListView(
      physics: const AlwaysScrollableScrollPhysics(),
      padding: const EdgeInsets.fromLTRB(28, 72, 28, 40),
      children: [
        Icon(
          Icons.mark_chat_read_outlined,
          size: 48,
          color: colors.onSurfaceVariant,
        ),
        const SizedBox(height: 14),
        const Text(
          'Chưa có tin nhắn nào được quét',
          textAlign: TextAlign.center,
          style: TextStyle(fontSize: 17, fontWeight: FontWeight.w700),
        ),
        const SizedBox(height: 8),
        Text(
          widget.sender.isZalo
              ? 'Chưa có tin nhắn Zalo nào được phân tích từ người gửi này.'
              : 'Chỉ tự động phân tích SMS mới đến từ đầu số này kể từ lúc đăng ký theo dõi.',
          textAlign: TextAlign.center,
          style: TextStyle(
            fontSize: 14,
            height: 1.45,
            color: colors.onSurfaceVariant,
          ),
        ),
      ],
    );
  }
}

class _SmsTimelineBubble extends StatelessWidget {
  const _SmsTimelineBubble({required this.item, required this.onTap});

  final AnalyzedSmsItem item;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final isDark = theme.brightness == Brightness.dark;
    final bubbleBg = isDark ? const Color(0xFF171F30) : Colors.white;
    final bubbleBorder = item.isScamRisk
        ? (isDark ? const Color(0xFF6B2A30) : AppTheme.errorBorder)
        : (isDark ? const Color(0xFF2B3850) : AppTheme.border);

    return Align(
      alignment: Alignment.centerLeft,
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 340),
        child: Material(
          key: Key('sms_thread_bubble_${item.id}'),
          color: bubbleBg,
          shape: RoundedRectangleBorder(
            borderRadius: const BorderRadius.only(
              topLeft: Radius.circular(6),
              topRight: Radius.circular(18),
              bottomLeft: Radius.circular(18),
              bottomRight: Radius.circular(18),
            ),
            side: BorderSide(color: bubbleBorder),
          ),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            onTap: onTap,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(14, 12, 14, 10),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    item.body.isEmpty
                        ? 'Chỉ khôi phục kết quả phân tích'
                        : item.body,
                    style: TextStyle(
                      fontSize: 14.5,
                      height: 1.45,
                      color: colors.onSurface,
                    ),
                  ),
                  const SizedBox(height: 10),
                  Wrap(
                    spacing: 8,
                    runSpacing: 6,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      SmsStatusBadgeWidget(badge: item.uiBadge, compact: true),
                      Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text(
                            'Chi tiết',
                            style: TextStyle(
                              fontSize: 12,
                              fontWeight: FontWeight.w600,
                              color: isDark
                                  ? const Color(0xFF9ACCFF)
                                  : AppTheme.blue,
                            ),
                          ),
                          Icon(
                            Icons.chevron_right_rounded,
                            size: 16,
                            color: isDark
                                ? const Color(0xFF9ACCFF)
                                : AppTheme.blue,
                          ),
                        ],
                      ),
                    ],
                  ),
                  if (item.isAnalyzing) ...[
                    const SizedBox(height: 8),
                    ClipRRect(
                      borderRadius: BorderRadius.circular(999),
                      child: LinearProgressIndicator(
                        key: Key('sms_thread_analyzing_bar_${item.id}'),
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
          ),
        ),
      ),
    );
  }
}
