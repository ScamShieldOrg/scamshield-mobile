import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import '../../app/auth_state.dart';
import '../../core/theme/app_theme.dart';
import '../report/report_screen.dart';
import '../report/report_target_validation.dart';
import '../shared/annotated_sensitive_text.dart';
import '../shared/tier2_analysis_model.dart';
import '../shared/tier2_analysis_panel.dart';
import 'sms_analysis_channel.dart';
import 'sms_analysis_models.dart';
import 'sms_native_block_banner.dart';
import 'sms_status_badge.dart';

class SmsAnalysisDetailScreen extends StatefulWidget {
  const SmsAnalysisDetailScreen({
    super.key,
    required this.initialRecord,
    required this.gateway,
    this.accessToken,
    this.onSignOut,
    this.onLightModeChanged,
  });

  final AnalyzedSmsItem initialRecord;
  final SmsAnalysisGateway gateway;
  final String? accessToken;
  final VoidCallback? onSignOut;
  final ValueChanged<bool>? onLightModeChanged;

  @override
  State<SmsAnalysisDetailScreen> createState() =>
      _SmsAnalysisDetailScreenState();
}

class _SmsAnalysisDetailScreenState extends State<SmsAnalysisDetailScreen>
    with WidgetsBindingObserver {
  final _contentCardKey = GlobalKey();
  late AnalyzedSmsItem _record;
  AnnotatedTextSegment? _selectedSegment;
  String? _selectedHighlightKey;
  bool _retrying = false;
  bool _deleting = false;
  bool _openingNativeBlock = false;

  StreamSubscription<String>? _eventSub;
  Timer? _analyzingPollTimer;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _record = widget.initialRecord;
    _reloadRecord();
    _eventSub = widget.gateway.events.listen((event) {
      if (event == 'records_changed') {
        _reloadRecord();
      }
    });
    _ensureAnalyzingPoll();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      _reloadRecord();
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _eventSub?.cancel();
    _analyzingPollTimer?.cancel();
    super.dispose();
  }

  void _ensureAnalyzingPoll() {
    _analyzingPollTimer?.cancel();
    if (_record.isAnalyzing) {
      _analyzingPollTimer = Timer.periodic(
        const Duration(seconds: 2),
        (_) => _reloadRecord(),
      );
    }
  }

  Future<void> _reloadRecord() async {
    try {
      final latest = await widget.gateway.getMessageById(_record.id);
      if (!mounted) return;
      setState(() {
        if (latest != null) {
          _record = latest;
        }
        _retrying = false;
      });
      _ensureAnalyzingPoll();
    } catch (_) {
      if (mounted) {
        setState(() => _retrying = false);
      }
    }
  }

  Future<void> _retryAnalysis() async {
    if (_retrying || !_record.canRetry) return;
    setState(() => _retrying = true);
    try {
      final started = await widget.gateway.retrySmsAnalysis(_record.id);
      if (!mounted) return;
      if (!started) {
        setState(() => _retrying = false);
        ScaffoldMessenger.of(context)
          ..hideCurrentSnackBar()
          ..showSnackBar(
            const SnackBar(
              content: Text(
                'Không thể gửi yêu cầu phân tích lại lúc này. Vui lòng thử lại.',
              ),
            ),
          );
        return;
      }
      await _reloadRecord();
    } catch (_) {
      if (!mounted) return;
      setState(() => _retrying = false);
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(
          const SnackBar(
            content: Text(
              'Không thể gửi yêu cầu phân tích lại lúc này. Vui lòng thử lại.',
            ),
          ),
        );
    }
  }

  Future<void> _openNativeSmsBlock() async {
    if (_openingNativeBlock) return;
    final target = _record.rawSender.trim().isNotEmpty
        ? _record.rawSender.trim()
        : _record.canonicalSender.trim();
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

  Future<void> _copyBody() async {
    final text = _record.body.trim();
    if (text.isEmpty) return;
    await Clipboard.setData(ClipboardData(text: text));
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        const SnackBar(
          content: Text('Đã sao chép nội dung tin nhắn vào bộ nhớ tạm.'),
        ),
      );
  }

  Future<void> _confirmAndDelete() async {
    if (_deleting) return;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) {
        final colors = Theme.of(dialogContext).colorScheme;
        return AlertDialog(
          title: const Text('Xóa tin nhắn này?'),
          content: const Text(
            'Xóa kết quả khỏi thiết bị này. Nếu đang đồng bộ tin nhắn, kết quả cũng sẽ bị xóa trên cloud và các thiết bị khác. Dữ liệu gốc trên máy chủ vẫn được giữ.',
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
              child: const Text('Xóa'),
            ),
          ],
        );
      },
    );
    if (confirmed != true || !mounted) return;

    setState(() => _deleting = true);
    try {
      final deleted = await widget.gateway.deleteAnalyzedSms(_record.id);
      if (!mounted) return;
      if (!deleted) {
        ScaffoldMessenger.of(context)
          ..hideCurrentSnackBar()
          ..showSnackBar(
            const SnackBar(
              content: Text('Không thể xóa tin nhắn này. Vui lòng thử lại.'),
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
          const SnackBar(
            content: Text('Không thể xóa tin nhắn này. Vui lòng thử lại.'),
          ),
        );
    } finally {
      if (mounted) {
        setState(() => _deleting = false);
      }
    }
  }

  void _openReportScreen() {
    final token =
        context.read<AuthState?>()?.session?.accessToken ?? widget.accessToken;
    if (token == null || token.isEmpty) {
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(
          const SnackBar(
            content: Text('Vui lòng đăng nhập lại để gửi báo cáo lừa đảo.'),
          ),
        );
      return;
    }

    final tier2 = _record.tier2Analysis;
    final rawSender = _record.rawSender.trim();
    ReportTargetType? initialTarget;
    String? initialValue;
    String? initialPhone;

    if (matchesReportTarget(ReportTargetType.phone, rawSender)) {
      initialTarget = ReportTargetType.phone;
      initialValue = rawSender;
      initialPhone = rawSender;
    } else if (tier2 != null &&
        tier2.detectedUrls.isNotEmpty &&
        matchesReportTarget(
          ReportTargetType.website,
          tier2.detectedUrls.first,
        )) {
      initialTarget = ReportTargetType.website;
      initialValue = tier2.detectedUrls.first;
    } else if (_record.normalizedDigits.isNotEmpty) {
      initialPhone = _record.normalizedDigits;
    }

    final description = _record.body.trim().isNotEmpty
        ? _record.body.trim().characters.take(2000).toString()
        : null;

    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => ReportScreen(
          accessToken: token,
          initialTarget: initialTarget,
          initialValue: initialValue,
          initialDescription: description,
          initialPhoneNumber: initialPhone,
          onSignOut: widget.onSignOut,
          onLightModeChanged: widget.onLightModeChanged,
        ),
      ),
    );
  }

  List<AnnotatedTextSegment> _buildBodySegments() {
    final tier2 = _record.tier2Analysis;
    return buildAnnotatedTextSegments(
      _record.body,
      sensitiveHighlights: tier2?.sensitiveHighlights ?? const [],
      detectedUrls: tier2?.detectedUrls ?? const [],
      isOfficialUrl: false,
      detectedPhones: tier2?.detectedPhones ?? const [],
      isOfficialHotline: false,
      urgencyKeywords: tier2?.urgencyKeywords ?? const [],
      fallbackKeywords: _record.evidence
          .where((phrase) => !isInvalidSmsEvidencePhrase(phrase))
          .toList(growable: false),
      isSafeVerdict: _record.isSafe,
    );
  }

  void _onSelectKeywordChip(SensitiveHighlight highlight) {
    final targetKey = highlight.phraseKey;
    final segments = _buildBodySegments();
    AnnotatedTextSegment? matchedSegment;
    for (final seg in segments) {
      if (seg.isInteractive && seg.phraseKey == targetKey) {
        matchedSegment = seg;
        break;
      }
    }

    matchedSegment ??= AnnotatedTextSegment(
      id: 'chip-$targetKey',
      phraseKey: targetKey,
      text: highlight.phrase,
      kind: switch (highlight.severity) {
        HighlightSeverity.info => AnnotatedSegmentKind.tier2Info,
        HighlightSeverity.warning => AnnotatedSegmentKind.tier2Warning,
        HighlightSeverity.danger =>
          _record.isSafe
              ? AnnotatedSegmentKind.tier2Info
              : AnnotatedSegmentKind.tier2Danger,
      },
      label: highlight.effectiveLabel,
      reason: highlight.effectiveReason,
    );

    setState(() {
      _selectedHighlightKey = targetKey;
      _selectedSegment = matchedSegment;
    });

    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final ctx = _contentCardKey.currentContext;
      if (ctx != null) {
        Scrollable.ensureVisible(
          ctx,
          duration: const Duration(milliseconds: 280),
          curve: Curves.easeOutCubic,
          alignment: 0.08,
        );
      }
    });
  }

  void _onTapSegment(AnnotatedTextSegment segment) {
    setState(() {
      final same =
          _selectedHighlightKey == segment.phraseKey &&
          _selectedSegment?.text == segment.text;
      if (same) {
        _selectedHighlightKey = null;
        _selectedSegment = null;
      } else {
        _selectedHighlightKey = segment.phraseKey;
        _selectedSegment = segment;
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final isDark = theme.brightness == Brightness.dark;
    final cardColor = isDark ? const Color(0xFF171F30) : Colors.white;
    final borderColor = isDark ? const Color(0xFF2B3850) : AppTheme.border;
    final secondaryInk = colors.onSurfaceVariant;

    return Scaffold(
      appBar: AppBar(
        centerTitle: true,
        title: Text(
          _record.source == 'ZALO'
              ? 'Chi tiết phân tích Zalo'
              : 'Chi tiết phân tích SMS',
          style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 17),
        ),
        actions: [
          IconButton(
            key: const Key('sms_detail_delete_button'),
            tooltip: 'Xóa tin nhắn',
            onPressed: _deleting ? null : _confirmAndDelete,
            icon: Icon(
              Icons.delete_outline_rounded,
              color: isDark ? const Color(0xFFFCA5A5) : AppTheme.error,
            ),
          ),
        ],
      ),
      body: SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(16, 14, 16, 32),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              _buildVerdictHero(context, isDark: isDark),
              if (!_record.isZalo && _record.isScamRisk) ...[
                const SizedBox(height: 14),
                SmsNativeBlockBanner(
                  buttonKey: const Key('sms_detail_native_block_button'),
                  busy: _openingNativeBlock,
                  onBlockPressed: _openNativeSmsBlock,
                ),
              ],
              const SizedBox(height: 16),
              KeyedSubtree(
                key: _contentCardKey,
                child: _buildSmsContentCard(
                  context,
                  cardColor: cardColor,
                  borderColor: borderColor,
                  secondaryInk: secondaryInk,
                ),
              ),
              const SizedBox(height: 14),
              _buildAnalysisCard(
                context,
                cardColor: cardColor,
                borderColor: borderColor,
                secondaryInk: secondaryInk,
              ),
              const SizedBox(height: 14),
              _buildMetadataCard(
                context,
                cardColor: cardColor,
                borderColor: borderColor,
                secondaryInk: secondaryInk,
              ),
              const SizedBox(height: 14),
              _buildActionsCard(
                context,
                cardColor: cardColor,
                borderColor: borderColor,
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildVerdictHero(BuildContext context, {required bool isDark}) {
    final showScore =
        (_record.isScamRisk || _record.isSafe) && _record.riskScore > 0;
    return Column(
      key: const Key('sms_detail_verdict_hero'),
      children: [
        SmsSenderAvatar(
          displaySender: _record.displaySender,
          isScamRisk: _record.isScamRisk,
          radius: 30,
        ),
        const SizedBox(height: 10),
        Text(
          _record.displaySender,
          textAlign: TextAlign.center,
          style: const TextStyle(
            fontSize: 21,
            fontWeight: FontWeight.w800,
            letterSpacing: -0.3,
          ),
        ),
        const SizedBox(height: 8),
        Wrap(
          spacing: 8,
          runSpacing: 6,
          alignment: WrapAlignment.center,
          children: [
            SmsStatusBadgeWidget(badge: _record.uiBadge, compact: false),
            if (showScore)
              Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 10,
                  vertical: 5,
                ),
                decoration: BoxDecoration(
                  color: isDark ? const Color(0xFF1F2B42) : AppTheme.muted,
                  borderRadius: BorderRadius.circular(999),
                  border: Border.all(
                    color: isDark ? const Color(0xFF35435A) : AppTheme.border,
                  ),
                ),
                child: Text(
                  'Điểm rủi ro: ${_record.riskScore.round()}%',
                  style: TextStyle(
                    fontSize: 12.5,
                    fontWeight: FontWeight.w700,
                    color: isDark ? const Color(0xFFEAF1FF) : AppTheme.ink,
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                ),
              ),
          ],
        ),
      ],
    );
  }

  Widget _buildSmsContentCard(
    BuildContext context, {
    required Color cardColor,
    required Color borderColor,
    required Color secondaryInk,
  }) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    if (_record.body.isEmpty && _record.id.startsWith('cloud:MESSAGE:')) {
      return const ListTile(
        leading: Icon(Icons.cloud_done_outlined),
        title: Text('Kết quả đã đồng bộ'),
        subtitle: Text(
          'Nội dung tin nhắn gốc không được đồng bộ sang thiết bị này.',
        ),
      );
    }
    final bodySurface = isDark
        ? const Color(0xFF1F2A40)
        : const Color(0xFFF3F6FB);
    final segments = _buildBodySegments();
    final baseStyle = TextStyle(
      fontSize: 14.5,
      height: 1.55,
      color: theme.colorScheme.onSurface,
    );

    return Container(
      key: const Key('sms_detail_content_card'),
      decoration: BoxDecoration(
        color: cardColor,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: borderColor),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 12, 12, 10),
            child: Row(
              children: [
                const Expanded(
                  child: Text(
                    'Nội dung tin nhắn',
                    style: TextStyle(fontSize: 15, fontWeight: FontWeight.w700),
                  ),
                ),
                IconButton(
                  key: const Key('sms_detail_copy_button'),
                  tooltip: 'Sao chép nội dung tin nhắn',
                  onPressed: _copyBody,
                  visualDensity: VisualDensity.compact,
                  icon: Icon(Icons.copy_rounded, size: 18, color: secondaryInk),
                ),
              ],
            ),
          ),
          Divider(height: 1, color: borderColor),
          Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Container(
                  padding: const EdgeInsets.all(14),
                  decoration: BoxDecoration(
                    color: bodySurface,
                    borderRadius: BorderRadius.circular(14),
                    border: Border.all(color: borderColor),
                  ),
                  child: AnnotatedTextLine(
                    segments: segments,
                    baseStyle: baseStyle,
                    selectedPhraseKey: _selectedHighlightKey,
                    onTapSegment: _onTapSegment,
                  ),
                ),
                AnimatedSwitcher(
                  duration: const Duration(milliseconds: 180),
                  switchInCurve: Curves.easeOutCubic,
                  switchOutCurve: Curves.easeInCubic,
                  child: _selectedSegment != null
                      ? Padding(
                          key: ValueKey(_selectedSegment!.id),
                          padding: const EdgeInsets.only(top: 12),
                          child: HighlightReasonCard(
                            segment: _selectedSegment!,
                            onClose: () => setState(() {
                              _selectedHighlightKey = null;
                              _selectedSegment = null;
                            }),
                          ),
                        )
                      : const SizedBox.shrink(),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildAnalysisCard(
    BuildContext context, {
    required Color cardColor,
    required Color borderColor,
    required Color secondaryInk,
  }) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final colors = Theme.of(context).colorScheme;
    final progressSurface = isDark
        ? const Color(0xFF1F2A40)
        : const Color(0xFFF3F6FB);

    return Container(
      key: const Key('sms_detail_analysis_card'),
      decoration: BoxDecoration(
        color: cardColor,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: borderColor),
      ),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                const Expanded(
                  child: Text(
                    'Kết quả phân tích AI',
                    style: TextStyle(fontSize: 15, fontWeight: FontWeight.w700),
                  ),
                ),
                if ((_record.isScamRisk || _record.isSafe) &&
                    _record.tierExecuted > 0)
                  Text(
                    'Tầng ${_record.tierExecuted}',
                    style: TextStyle(
                      fontSize: 12.5,
                      fontWeight: FontWeight.w600,
                      color: secondaryInk,
                    ),
                  ),
              ],
            ),
            const SizedBox(height: 12),
            if (_record.isAnalyzing)
              Container(
                padding: const EdgeInsets.all(14),
                decoration: BoxDecoration(
                  color: progressSurface,
                  borderRadius: BorderRadius.circular(14),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Row(
                      children: [
                        SizedBox(
                          width: 18,
                          height: 18,
                          child: CircularProgressIndicator(
                            strokeWidth: 2.2,
                            color: colors.primary,
                          ),
                        ),
                        const SizedBox(width: 12),
                        const Expanded(
                          child: Text(
                            'Đang phân tích dấu hiệu lừa đảo bằng AI...',
                            style: TextStyle(fontSize: 13.5, height: 1.35),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 10),
                    ClipRRect(
                      borderRadius: const BorderRadius.all(
                        Radius.circular(999),
                      ),
                      child: LinearProgressIndicator(
                        key: const Key('sms_detail_analyzing_bar'),
                        minHeight: 6,
                        color: isDark ? AppTheme.shieldBlue : AppTheme.blue,
                        backgroundColor: isDark
                            ? const Color(0xFF1F3250)
                            : const Color(0xFFE0ECF8),
                      ),
                    ),
                  ],
                ),
              )
            else if (_record.isUnanalyzed)
              _buildUnanalyzedState(
                context,
                isDark: isDark,
                secondaryInk: secondaryInk,
              )
            else
              _buildCompletedAnalysisContent(
                context,
                isDark: isDark,
                secondaryInk: secondaryInk,
              ),
          ],
        ),
      ),
    );
  }

  Widget _buildUnanalyzedState(
    BuildContext context, {
    required bool isDark,
    required Color secondaryInk,
  }) {
    final isNetworkError =
        _record.isFailed && _record.resolvedErrorType == SmsErrorType.network;
    final boxBg = isNetworkError
        ? (isDark ? const Color(0xFF1E2B42) : const Color(0xFFF1F5FB))
        : (isDark ? const Color(0xFF232D40) : AppTheme.muted);
    final boxBorder = isNetworkError
        ? (isDark ? const Color(0xFF354A6E) : const Color(0xFFC8D7EE))
        : (isDark ? const Color(0xFF35435A) : AppTheme.border);
    final titleColor = isDark ? const Color(0xFFEAF1FF) : AppTheme.navyMid;

    final title = _record.isFailed
        ? (isNetworkError
              ? 'Lỗi kết nối đường truyền'
              : 'Tin nhắn chưa được phân tích')
        : 'Tin nhắn chưa có kết quả phân tích';
    final detail = !_record.canRetry
        ? 'Không thể phân tích lại vì thiết bị này không có nội dung tin nhắn gốc.'
        : _record.isFailed
        ? _record.displayErrorMessage
        : 'Hệ thống chưa đủ dữ liệu kết luận cho tin nhắn này. Bạn có thể bấm Phân tích lại để kiểm tra.';

    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: boxBg,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: boxBorder),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            title,
            style: TextStyle(fontWeight: FontWeight.w700, color: titleColor),
          ),
          const SizedBox(height: 4),
          Text(detail, style: TextStyle(fontSize: 13, color: secondaryInk)),
          if (_record.canRetry) ...[
            const SizedBox(height: 12),
            FilledButton.icon(
              key: const Key('sms_detail_retry_button'),
              onPressed: _retrying ? null : _retryAnalysis,
              style: FilledButton.styleFrom(
                backgroundColor: isDark
                    ? const Color(0xFF9ACCFF)
                    : AppTheme.navy,
                foregroundColor: isDark
                    ? const Color(0xFF0B2545)
                    : Colors.white,
              ),
              icon: const Icon(Icons.refresh_rounded, size: 18),
              label: Text(_retrying ? 'Đang gửi lại...' : 'Phân tích lại'),
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildCompletedAnalysisContent(
    BuildContext context, {
    required bool isDark,
    required Color secondaryInk,
  }) {
    final tier2 = _record.tier2Analysis;
    final highlights = _record.resolvedHighlights;
    final takeaway = _record.summary.trim().isNotEmpty
        ? stripCouncilMarkdownTakeaway(
            _record.summary,
            verdict: _record.verdict,
          )
        : (_record.isScamRisk
              ? 'Tin nhắn có dấu hiệu rủi ro lừa đảo cao. Không bấm vào đường dẫn lạ và không cung cấp mã OTP.'
              : 'Chưa phát hiện dấu hiệu lừa đảo trong nội dung tin nhắn này.');

    final smsSignals = <Tier2SignalItem>[
      Tier2SignalItem(
        title: 'Đánh giá tổng thể tin nhắn',
        description: takeaway,
        dotTone: _record.isScamRisk
            ? Tier2SignalDotTone.danger
            : Tier2SignalDotTone.info,
        statusBadge: _record.riskScore > 0
            ? '${_record.riskScore.round()}/100'
            : null,
        badgeTone: Tier2SignalDotTone.neutral,
      ),
      if (highlights.isNotEmpty)
        Tier2SignalItem(
          title: 'Cụm từ nổi bật trích xuất',
          description:
              'Các cụm từ nhạy cảm đã được đánh dấu trực tiếp trong nội dung tin nhắn.',
          dotTone: _record.isSafe
              ? Tier2SignalDotTone.info
              : Tier2SignalDotTone.danger,
          statusBadge: '${highlights.length} cụm từ',
        ),
      if (_record.aiLatencyMs > 0)
        Tier2SignalItem(
          title: 'Thời gian xử lý AI',
          description:
              'Phân tích hoàn tất trong ${_record.aiLatencyMs.round()} ms.',
          dotTone: Tier2SignalDotTone.info,
          statusBadge: _record.tierExecuted > 0
              ? 'Tầng ${_record.tierExecuted}'
              : null,
        ),
    ];

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (_record.scamType.isNotEmpty && _record.isScamRisk) ...[
          Text(
            _record.scamType,
            style: TextStyle(
              fontSize: 15,
              fontWeight: FontWeight.w700,
              color: isDark ? const Color(0xFFFCA5A5) : AppTheme.error,
            ),
          ),
          const SizedBox(height: 4),
        ],
        Text(takeaway, style: const TextStyle(fontSize: 14, height: 1.45)),
        if (_record.safetyGuidance.isNotEmpty) ...[
          const SizedBox(height: 12),
          Container(
            key: const Key('sms_detail_safety_guidance_box'),
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: isDark ? const Color(0xFF1D3352) : const Color(0xFFEAF3FF),
              borderRadius: BorderRadius.circular(12),
              border: Border.all(
                color: isDark
                    ? const Color(0xFF33527F)
                    : const Color(0xFFBFD9FA),
              ),
            ),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Icon(
                  Icons.shield_outlined,
                  size: 18,
                  color: isDark ? const Color(0xFF9ACCFF) : AppTheme.blue,
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Khuyến nghị an toàn',
                        style: TextStyle(
                          fontSize: 12.5,
                          fontWeight: FontWeight.w700,
                          color: isDark
                              ? const Color(0xFFEAF1FF)
                              : AppTheme.navyMid,
                        ),
                      ),
                      const SizedBox(height: 3),
                      Text(
                        _record.safetyGuidance,
                        style: TextStyle(
                          fontSize: 13,
                          height: 1.4,
                          color: isDark
                              ? const Color(0xFFBED8F8)
                              : AppTheme.navyLight,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ],
        if (highlights.isNotEmpty) ...[
          const SizedBox(height: 12),
          Row(
            children: [
              Icon(Icons.touch_app_outlined, size: 14, color: secondaryInk),
              const SizedBox(width: 5),
              Expanded(
                child: Text(
                  'Từ khóa nhạy cảm · chạm để xem giải thích',
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                    color: secondaryInk,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          SensitiveKeywordChips(
            highlights: highlights,
            selectedPhraseKey: _selectedHighlightKey,
            onTapHighlight: _onSelectKeywordChip,
          ),
        ],
        if (tier2 != null) ...[
          const SizedBox(height: 14),
          Tier2EvidenceCard(
            key: ValueKey('sms_tier2_${_record.id}'),
            data: tier2,
            signals: smsSignals,
            embedded: true,
            initiallyExpanded: true,
          ),
        ],
      ],
    );
  }

  Widget _buildMetadataCard(
    BuildContext context, {
    required Color cardColor,
    required Color borderColor,
    required Color secondaryInk,
  }) {
    final sourceLabel = _record.source == 'ZALO' ? 'Zalo' : 'Tin nhắn SMS';
    return Container(
      key: const Key('sms_detail_metadata_card'),
      decoration: BoxDecoration(
        color: cardColor,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: borderColor),
      ),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const Text(
              'Thông tin tin nhắn',
              style: TextStyle(fontSize: 15, fontWeight: FontWeight.w700),
            ),
            const SizedBox(height: 10),
            _MetadataRow(
              label: 'Người gửi',
              value: _record.formattedSender,
              secondaryInk: secondaryInk,
            ),
            const SizedBox(height: 8),
            _MetadataRow(
              label: 'Nguồn',
              value: sourceLabel,
              secondaryInk: secondaryInk,
            ),
            const SizedBox(height: 8),
            _MetadataRow(
              label: 'Thời gian nhận',
              value: formatSmsDetailTimestamp(_record.receivedAt),
              secondaryInk: secondaryInk,
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildActionsCard(
    BuildContext context, {
    required Color cardColor,
    required Color borderColor,
  }) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final dangerColor = isDark ? const Color(0xFFFCA5A5) : AppTheme.error;

    return Material(
      key: const Key('sms_detail_actions_card'),
      color: cardColor,
      clipBehavior: Clip.antiAlias,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(18),
        side: BorderSide(color: borderColor),
      ),
      child: Column(
        children: [
          ListTile(
            key: const Key('sms_detail_report_button'),
            leading: Icon(
              Icons.report_gmailerrorred_rounded,
              color: dangerColor,
            ),
            title: Text(
              'Báo cáo lừa đảo',
              style: TextStyle(fontWeight: FontWeight.w600, color: dangerColor),
            ),
            trailing: const Icon(Icons.chevron_right_rounded, size: 20),
            onTap: _openReportScreen,
          ),
          Divider(height: 1, indent: 54, color: borderColor),
          if (_record.body.isNotEmpty) ...[
            ListTile(
              key: const Key('sms_detail_action_copy'),
              leading: const Icon(Icons.copy_rounded),
              title: const Text(
                'Sao chép nội dung tin nhắn',
                style: TextStyle(fontWeight: FontWeight.w600),
              ),
              onTap: _copyBody,
            ),
            Divider(height: 1, indent: 54, color: borderColor),
          ],
          ListTile(
            key: const Key('sms_detail_action_delete'),
            leading: Icon(Icons.delete_outline_rounded, color: dangerColor),
            title: Text(
              'Xóa tin nhắn này',
              style: TextStyle(fontWeight: FontWeight.w600, color: dangerColor),
            ),
            onTap: _deleting ? null : _confirmAndDelete,
          ),
        ],
      ),
    );
  }
}

class _MetadataRow extends StatelessWidget {
  const _MetadataRow({
    required this.label,
    required this.value,
    required this.secondaryInk,
  });

  final String label;
  final String value;
  final Color secondaryInk;

  @override
  Widget build(BuildContext context) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SizedBox(
          width: 112,
          child: Text(
            label,
            style: TextStyle(fontSize: 13.5, color: secondaryInk),
          ),
        ),
        const SizedBox(width: 8),
        Expanded(
          child: Text(
            value,
            textAlign: TextAlign.end,
            style: const TextStyle(
              fontSize: 13.5,
              fontWeight: FontWeight.w600,
              fontFeatures: [FontFeature.tabularFigures()],
            ),
          ),
        ),
      ],
    );
  }
}
