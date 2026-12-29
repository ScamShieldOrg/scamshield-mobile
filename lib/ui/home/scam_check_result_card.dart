import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../data/services/scam_check_service.dart';
import '../shared/annotated_sensitive_text.dart';
import '../shared/tier2_analysis_model.dart';
import '../shared/tier2_analysis_panel.dart';
import 'scam_check_phone_warning.dart';
import 'scam_check_validation.dart';

const Map<String, ({String name, String hotline})> _bankHotlines = {
  'VIETCOMBANK': (name: 'Vietcombank', hotline: '1900 54 54 13'),
  'BIDV': (name: 'BIDV', hotline: '1900 9247'),
  'MB': (name: 'MB Bank', hotline: '1900 54 54 26'),
  'TECHCOMBANK': (name: 'Techcombank', hotline: '1800 58 88 22'),
  'AGRIBANK': (name: 'Agribank', hotline: '1900 55 88 18'),
  'ACB': (name: 'ACB', hotline: '1900 54 54 86'),
  'VPBANK': (name: 'VPBank', hotline: '1900 54 54 15'),
};

int? normalizeConfidencePercent(num? confidence) {
  if (confidence == null ||
      !confidence.isFinite ||
      confidence < 0 ||
      confidence > 100) {
    return null;
  }
  final pct = confidence <= 1 ? (confidence * 100).round() : confidence.round();
  return pct.clamp(0, 100);
}

({String name, String hotline})? _matchBankHotline({
  required String? senderHeader,
  required String? scamType,
  required String rawExplanation,
  required String? checkedMessage,
}) {
  final haystack =
      '${senderHeader ?? ''} ${scamType ?? ''} $rawExplanation ${checkedMessage ?? ''}'
          .toLowerCase();
  if (haystack.contains('vcb') || haystack.contains('vietcombank')) {
    return _bankHotlines['VIETCOMBANK'];
  }
  if (haystack.contains('bidv')) return _bankHotlines['BIDV'];
  if (haystack.contains('techcombank') || haystack.contains('tcb')) {
    return _bankHotlines['TECHCOMBANK'];
  }
  if (haystack.contains('mbbank') ||
      RegExp(r'\bmb\b', caseSensitive: false).hasMatch(haystack)) {
    return _bankHotlines['MB'];
  }
  if (haystack.contains('agribank')) return _bankHotlines['AGRIBANK'];
  if (RegExp(r'\bacb\b', caseSensitive: false).hasMatch(haystack)) {
    return _bankHotlines['ACB'];
  }
  if (haystack.contains('vpbank')) return _bankHotlines['VPBANK'];
  return null;
}

class ScamCheckResultCard extends StatelessWidget {
  const ScamCheckResultCard({
    super.key,
    required this.result,
    required this.inputLabel,
    this.inputType,
    this.checkedPhone,
    this.checkedMessage,
    this.isStale = false,
    this.onReport,
    this.onAppeal,
  });

  final ScamCheckResult result;
  final String inputLabel;
  final ScamCheckType? inputType;
  final String? checkedPhone;
  final String? checkedMessage;
  final bool isStale;
  final VoidCallback? onReport;
  final VoidCallback? onAppeal;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final isDark = theme.brightness == Brightness.dark;
    final verdict = result.verdict.trim().toUpperCase();
    final (title, icon, accent) = switch (verdict) {
      'SCAM_RISK' || 'DANGEROUS' => (
        'Nguy cơ lừa đảo cao',
        Icons.gpp_bad_outlined,
        colors.error,
      ),
      'SUSPICIOUS' => (
        'Có dấu hiệu đáng ngờ',
        Icons.warning_amber_rounded,
        isDark ? const Color(0xFFFCD34D) : const Color(0xFFB45309),
      ),
      'LOW_RISK' || 'SAFE' => (
        'Rủi ro thấp',
        Icons.verified_user_outlined,
        isDark ? const Color(0xFF6EE7B7) : const Color(0xFF047857),
      ),
      _ => (
        'Chưa đủ dữ liệu để kết luận',
        Icons.help_outline_rounded,
        colors.onSurfaceVariant,
      ),
    };

    final redBlacklist =
        (verdict == 'DANGEROUS' || verdict == 'SCAM_RISK') &&
        result.decidedByStage == 'BLACKLIST';
    final matched = result.matchedIndicator;
    final warningPhone = !redBlacklist
        ? null
        : matched == null
        ? checkedPhone
        : matched.type.toUpperCase() == 'PHONE'
        ? matched.value
        : null;
    final unknown = verdict == 'UNKNOWN';
    final isTrusted = isSafeRiskLevel(verdict);
    final isDangerous = isScamRiskLevel(verdict);
    final isSuspicious = verdict == 'SUSPICIOUS';
    final isAtRisk = isDangerous || isSuspicious;
    final isCuratedOnly =
        inputType == ScamCheckType.phone ||
        inputType == ScamCheckType.bankAccount ||
        (inputType == null &&
            (inputLabel == 'Số điện thoại' ||
                inputLabel == 'Số tài khoản' ||
                inputLabel == 'Tài khoản ngân hàng'));
    final isCommunitySignal = result.decidedByStage == 'COMMUNITY_SIGNAL';
    final statusPillLabel = switch (verdict) {
      'SCAM_RISK' || 'DANGEROUS' => 'Nguy cơ cao · Dừng lại',
      'SUSPICIOUS' => 'Đáng ngờ · Cần kiểm chứng',
      'LOW_RISK' || 'SAFE' => 'An toàn · Rủi ro thấp',
      _ => 'Chưa đủ căn cứ',
    };
    final riskZoneLabel = switch (verdict) {
      'SCAM_RISK' || 'DANGEROUS' => 'Rủi ro cao',
      'SUSPICIOUS' => 'Cần cảnh giác',
      'LOW_RISK' || 'SAFE' => 'Rủi ro thấp',
      _ => 'Chưa đủ căn cứ',
    };
    final confidencePct = unknown
        ? null
        : normalizeConfidencePercent(result.confidence);
    final action = redBlacklist ? onAppeal : onReport;
    final primary =
        redBlacklist ||
        unknown ||
        const {'DANGEROUS', 'SCAM_RISK', 'SUSPICIOUS'}.contains(verdict);

    final rawExplanation = result.explanation?.trim() ?? '';
    final technicalSummary =
        RegExp(
          r'độ tự tin|độ tin cậy|đánh giá đa chiều|tỷ lệ đồng thuận|chuyên gia AI|\btier\s*[12]\b|\bthreshold\b|>=|≤|≥',
          caseSensitive: false,
        ).hasMatch(rawExplanation) ||
        rawExplanation.length > 320;
    final explanation = redBlacklist
        ? 'Nội dung đã được xác nhận trong danh sách cảnh báo lừa đảo.\n'
              'Báo cáo về đối tượng này đã được xác minh.'
        : technicalSummary
        ? ''
        : rawExplanation;

    final guidance = result.guidance?.trim() ?? '';
    final recommendations = result.recommendations
        .map((step) => step.trim())
        .where((step) => step.isNotEmpty && step != explanation)
        .toSet()
        .toList(growable: false);
    final rawSteps = recommendations.isNotEmpty
        ? recommendations
        : guidance.isNotEmpty && guidance != explanation
        ? guidance
              .replaceFirst(
                ', không làm theo hướng dẫn đe dọa và không cung cấp',
                '. Không làm theo hướng dẫn đe dọa. Không cung cấp',
              )
              .split(RegExp(r'(?<=[.!?])\s+(?=[\p{Lu}])|\r?\n+', unicode: true))
              .map((step) => step.trim())
              .where((step) => step.isNotEmpty)
              .toSet()
              .toList(growable: false)
        : technicalSummary && verdict == 'UNKNOWN'
        ? const [
            'Hãy kiểm chứng qua kênh chính thức trước khi làm theo yêu cầu trong nội dung này.',
          ]
        : const <String>[];
    final steps = rawSteps.take(3).toList(growable: false);
    final stepsHeading = switch (verdict) {
      'SCAM_RISK' || 'DANGEROUS' => 'Cần làm ngay',
      'SUSPICIOUS' => 'Nên kiểm chứng trước',
      'LOW_RISK' || 'SAFE' => 'Lưu ý an toàn',
      _ => 'Khuyến nghị phòng ngừa',
    };

    final score = result.riskScore;
    final scamType = switch (verdict) {
      'SCAM_RISK' ||
      'DANGEROUS' ||
      'SUSPICIOUS' ||
      'SAFE' ||
      'LOW_RISK' => result.scamType,
      _ => null,
    };

    final message = checkedMessage;
    final regexIndicators = message == null
        ? const <String>{}
        : scamCheckMessageSignals(message).map((match) => match[0]!).toSet();
    final regexLinks = regexIndicators
        .where((value) => parseScamCheckLink(value) != null)
        .toSet();
    final regexPhones = regexIndicators
        .where((value) => parseScamCheckLink(value) == null)
        .toSet();

    final resolvedTier2 = _resolveTier2Data(
      result: result,
      verdict: verdict,
      rawExplanation: rawExplanation,
      regexLinks: regexLinks,
      regexPhones: regexPhones,
    );

    final allUrls = {
      ...?resolvedTier2?.detectedUrls,
      ...regexLinks,
    }.toList(growable: false);
    final allPhones = {
      ...?resolvedTier2?.detectedPhones,
      ...regexPhones,
    }.toList(growable: false);
    final allUrgencyKeywords = {
      ...?resolvedTier2?.urgencyKeywords,
      ...result.urgencyKeywords,
    }.toList(growable: false);

    final matchedLink =
        matched != null && (matched.type == 'URL' || matched.type == 'DOMAIN')
        ? parseScamCheckLink(matched.value)
        : null;
    final unverifiedLinks = allUrls.where((value) {
      if (resolvedTier2?.isOfficialUrl == true) return false;
      final link = parseScamCheckLink(value);
      return !isTrusted ||
          matchedLink == null ||
          (matched?.type == 'DOMAIN'
              ? link?.host != matchedLink.host
              : link != matchedLink);
    }).toSet();
    final isOfficialUrl =
        (resolvedTier2?.isOfficialUrl ?? false) ||
        (allUrls.isNotEmpty && unverifiedLinks.isEmpty && isTrusted);
    final isOfficialHotline = resolvedTier2?.isOfficialHotline ?? false;

    final isDirectoryWhitelist =
        (matched != null && result.decidedByStage == 'WHITELIST') ||
        (isOfficialUrl && allUrls.isNotEmpty);

    final hasSynthesis =
        (resolvedTier2?.finalSynthesis?.trim().isNotEmpty ?? false);
    final technicalDetails = <String>{
      if (!hasSynthesis) ...[
        if (technicalSummary && rawExplanation.isNotEmpty) rawExplanation,
        if (result.technicalExplanation case final detail?)
          if (detail.trim().isNotEmpty && detail.trim() != explanation)
            detail.trim(),
      ],
    };

    final hasEvidence =
        warningPhone != null ||
        explanation.isNotEmpty ||
        allUrgencyKeywords.isNotEmpty;
    final showAnalysisPanel =
        warningPhone == null &&
        (message != null ||
            resolvedTier2 != null ||
            technicalDetails.isNotEmpty);
    final hasDetails =
        message != null || steps.isNotEmpty || hasEvidence || showAnalysisPanel;

    final panelData =
        resolvedTier2 ??
        Tier2AnalysisData(
          tierExecuted: 1,
          leadModel: result.technical?.model ?? 'ScamShield Core',
          elapsedMs: result.technical?.elapsedMs,
          consensusRatio: result.technical?.consensus,
          aiVerdict: result.technical?.aiVerdict ?? verdict,
          finalSynthesis: result.technical?.synthesis,
          detectedUrls: allUrls,
          isOfficialUrl: isOfficialUrl,
          detectedPhones: allPhones,
          isOfficialHotline: isOfficialHotline,
          urgencyKeywords: allUrgencyKeywords,
        );

    final signals = _buildSignals(
      context: context,
      matched: matched,
      redBlacklist: redBlacklist,
      isDirectoryWhitelist: isDirectoryWhitelist,
      isCommunitySignal: isCommunitySignal,
      isCuratedOnly: isCuratedOnly,
      brandIdentity: resolvedTier2?.brandIdentity,
      allUrls: allUrls,
      isOfficialUrl: isOfficialUrl,
      allPhones: allPhones,
      isOfficialHotline: isOfficialHotline,
      allUrgencyKeywords: allUrgencyKeywords,
      score: score,
      verdict: verdict,
      isDangerous: isDangerous,
      isTrusted: isTrusted,
      unknown: unknown,
      technicalSummary: technicalSummary,
      rawExplanation: rawExplanation,
    );

    final matchedBankHotline = !isCuratedOnly && isAtRisk
        ? _matchBankHotline(
            senderHeader: resolvedTier2?.brandIdentity?.senderHeader,
            scamType: scamType,
            rawExplanation: rawExplanation,
            checkedMessage: message,
          )
        : null;

    final provenanceStage = (result.decidedByStage ?? '').toUpperCase();
    final isTier2Provenance =
        panelData.isTier2Council ||
        panelData.tierExecuted == 2 ||
        panelData.executionProvenance == 'TIER2_FORENSIC_COUNCIL';
    final provenanceLabel = isTier2Provenance
        ? 'Chuyên gia AI đa chiều'
        : (isCuratedOnly ||
              provenanceStage == 'BLACKLIST' ||
              provenanceStage == 'WHITELIST' ||
              provenanceStage == 'COMMUNITY_SIGNAL')
        ? 'Tra cứu tài nguyên'
        : unknown
        ? 'Thận trọng'
        : 'Phân tích nhanh';
    final provenanceIcon = isTier2Provenance
        ? Icons.balance_rounded
        : unknown
        ? Icons.warning_amber_rounded
        : Icons.bolt_rounded;
    final provenanceElapsedMs =
        panelData.elapsedMs ?? result.technical?.elapsedMs;
    final cacheBadgeLabel = provenanceStage == 'CACHE_TIER2'
        ? 'AI chuyên gia đã kiểm tra'
        : provenanceStage.startsWith('CACHE')
        ? 'Kết quả bộ nhớ đệm'
        : null;

    String buildShareSummary() {
      final lines = <String>[
        '[ScamShield] Kết quả kiểm tra ($inputLabel): $title',
        if (scamType != null) 'Phân loại: $scamType',
        if (score != null) 'Điểm rủi ro: ${score.round()}/100 ($riskZoneLabel)',
        if (confidencePct != null) 'Độ tin cậy AI: $confidencePct%',
        if (explanation.isNotEmpty) 'Nhận định: $explanation',
        if (steps.isNotEmpty) 'Khuyến nghị: ${steps.first}',
      ];
      return lines.join('\n');
    }

    final header = Color.alphaBlend(
      accent.withValues(alpha: 0.09),
      colors.surface,
    );
    final headerAccent = colors.onSurfaceVariant;

    return Semantics(
      liveRegion: true,
      container: true,
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: colors.surface,
          border: Border.all(color: colors.outlineVariant),
          borderRadius: BorderRadius.circular(20),
        ),
        child: ClipRRect(
          borderRadius: BorderRadius.circular(19),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (isStale)
                Container(
                  key: const Key('scam_check_stale_banner'),
                  padding: const EdgeInsets.symmetric(
                    horizontal: 14,
                    vertical: 9,
                  ),
                  decoration: BoxDecoration(
                    color: isDark
                        ? const Color(0x33F59E0B)
                        : const Color(0x1FF59E0B),
                    border: Border(
                      bottom: BorderSide(
                        color: isDark
                            ? const Color(0x55FBBF24)
                            : const Color(0x55D97706),
                      ),
                    ),
                  ),
                  child: Row(
                    children: [
                      Icon(
                        Icons.info_outline_rounded,
                        size: 16,
                        color: isDark
                            ? const Color(0xFFFDE68A)
                            : const Color(0xFF92400E),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          'Nội dung ở ô nhập đã thay đổi. Bấm gửi lại để cập nhật kết quả mới.',
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: isDark
                                ? const Color(0xFFFDE68A)
                                : const Color(0xFF92400E),
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              _ProvenanceStrip(
                label: provenanceLabel,
                icon: provenanceIcon,
                elapsedMs: provenanceElapsedMs,
                cacheBadgeLabel: cacheBadgeLabel,
                isTier2: isTier2Provenance,
              ),
              ColoredBox(
                color: header,
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(14, 8, 14, 8),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Container(
                            padding: const EdgeInsets.all(6),
                            decoration: BoxDecoration(
                              color: accent.withValues(alpha: 0.13),
                              borderRadius: BorderRadius.circular(9),
                            ),
                            child: Icon(icon, color: accent, size: 18),
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: Text(
                              'Kết quả · $inputLabel',
                              style: theme.textTheme.labelLarge?.copyWith(
                                color: headerAccent,
                              ),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 6),
                      Text(
                        title,
                        style: theme.textTheme.titleLarge?.copyWith(
                          color: colors.onSurface,
                          fontWeight: FontWeight.w800,
                          height: 1.15,
                        ),
                      ),
                      const SizedBox(height: 6),
                      Wrap(
                        spacing: 8,
                        runSpacing: 6,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        children: [
                          Container(
                            key: const Key('scam_check_status_pill'),
                            padding: const EdgeInsets.symmetric(
                              horizontal: 8,
                              vertical: 3,
                            ),
                            decoration: BoxDecoration(
                              color: accent.withValues(alpha: 0.12),
                              borderRadius: BorderRadius.circular(8),
                              border: Border.all(
                                color: accent.withValues(alpha: 0.3),
                              ),
                            ),
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Container(
                                  width: 7,
                                  height: 7,
                                  decoration: BoxDecoration(
                                    color: accent,
                                    shape: BoxShape.circle,
                                  ),
                                ),
                                const SizedBox(width: 6),
                                Flexible(
                                  child: Text(
                                    statusPillLabel,
                                    style: theme.textTheme.labelMedium
                                        ?.copyWith(
                                          color: accent,
                                          fontWeight: FontWeight.w700,
                                        ),
                                  ),
                                ),
                              ],
                            ),
                          ),
                          if (scamType != null)
                            Container(
                              key: const Key('scam_check_scam_type_badge'),
                              padding: const EdgeInsets.symmetric(
                                horizontal: 9,
                                vertical: 4,
                              ),
                              decoration: BoxDecoration(
                                color: colors.surface,
                                borderRadius: BorderRadius.circular(8),
                                border: Border.all(
                                  color: colors.outlineVariant,
                                ),
                              ),
                              child: Text(
                                scamType,
                                style: theme.textTheme.labelMedium?.copyWith(
                                  color: colors.onSurface,
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                            ),
                        ],
                      ),
                    ],
                  ),
                ),
              ),
              if (score != null || confidencePct != null)
                Padding(
                  padding: EdgeInsets.fromLTRB(16, 12, 16, hasDetails ? 0 : 16),
                  child: _DualMetricsSection(
                    score: score,
                    riskZoneLabel: riskZoneLabel,
                    confidencePct: confidencePct,
                    accent: accent,
                  ),
                ),
              if (matchedBankHotline != null)
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
                  child: _BankEmergencyHotlineCard(
                    bankName: matchedBankHotline.name,
                    hotline: matchedBankHotline.hotline,
                  ),
                ),
              if (hasDetails)
                Padding(
                  padding: EdgeInsets.fromLTRB(
                    14,
                    10,
                    14,
                    action != null ? 0 : 10,
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      if (warningPhone != null) ...[
                        _SectionHeading(
                          icon: Icons.manage_search,
                          title: 'Nội dung cảnh báo',
                          color: colors.primary,
                        ),
                        const SizedBox(height: 12),
                        ScamCheckPhoneWarning(
                          key: ValueKey(warningPhone),
                          phone: warningPhone,
                        ),
                        if (steps.isNotEmpty) const Divider(height: 24),
                      ],
                      if (steps.isNotEmpty) ...[
                        _SectionHeading(
                          icon: Icons.shield_outlined,
                          title: stepsHeading,
                          color: colors.primary,
                        ),
                        const SizedBox(height: 8),
                        for (final step in steps)
                          Padding(
                            padding: const EdgeInsets.only(bottom: 6),
                            child: Row(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Padding(
                                  padding: const EdgeInsets.only(top: 4),
                                  child: Icon(
                                    Icons.chevron_right_rounded,
                                    size: 16,
                                    color: colors.secondary,
                                  ),
                                ),
                                const SizedBox(width: 6),
                                Expanded(
                                  child: _PlainParagraph(
                                    text: step,
                                    style: theme.textTheme.bodyMedium,
                                  ),
                                ),
                              ],
                            ),
                          ),
                      ],
                      if (warningPhone == null &&
                          message == null &&
                          hasEvidence) ...[
                        if (steps.isNotEmpty) const Divider(height: 20),
                        _SectionHeading(
                          icon: Icons.manage_search,
                          title: allUrgencyKeywords.isEmpty
                              ? 'Vì sao có kết quả này?'
                              : 'Dấu hiệu nhận biết',
                          color: colors.primary,
                        ),
                        if (explanation.isNotEmpty)
                          for (final paragraph
                              in redBlacklist
                                  ? explanation.split('\n')
                                  : [explanation]) ...[
                            const SizedBox(height: 5),
                            _PlainParagraph(
                              text: paragraph,
                              style: theme.textTheme.bodyMedium,
                            ),
                          ],
                      ],
                      if (message != null && message.isNotEmpty) ...[
                        if (steps.isNotEmpty || warningPhone != null)
                          const Divider(height: 24),
                        AnnotatedSensitiveMessageBox(
                          rawText: message,
                          sensitiveHighlights:
                              resolvedTier2?.sensitiveHighlights ?? const [],
                          detectedUrls: allUrls,
                          isOfficialUrl: isOfficialUrl,
                          detectedPhones: allPhones,
                          isOfficialHotline: isOfficialHotline,
                          urgencyKeywords: allUrgencyKeywords,
                          isSafeVerdict: isTrusted,
                        ),
                      ],
                      if (showAnalysisPanel) ...[
                        const SizedBox(height: 16),
                        Tier2EvidenceCard(
                          key: ObjectKey(result),
                          data: panelData,
                          signals: signals,
                          extraTechnicalDetails: technicalDetails.toList(
                            growable: false,
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
              Padding(
                padding: const EdgeInsets.fromLTRB(14, 0, 14, 10),
                child: _ResultFollowUp(
                  appeal: redBlacklist,
                  showHint: action != null && (redBlacklist || unknown),
                  primary: primary,
                  onPressed: action,
                  onCopySummary: () async {
                    await Clipboard.setData(
                      ClipboardData(text: buildShareSummary()),
                    );
                    if (!context.mounted) return;
                    final messenger = ScaffoldMessenger.maybeOf(context);
                    messenger
                      ?..hideCurrentSnackBar()
                      ..showSnackBar(
                        const SnackBar(
                          content: Text('Đã sao chép tóm tắt kết quả.'),
                        ),
                      );
                  },
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Tier2AnalysisData? _resolveTier2Data({
    required ScamCheckResult result,
    required String verdict,
    required String rawExplanation,
    required Set<String> regexLinks,
    required Set<String> regexPhones,
  }) {
    final structured = result.tier2Analysis;
    if (structured != null) {
      return structured.copyWith(
        detectedUrls: {
          ...structured.detectedUrls,
          ...regexLinks,
        }.toList(growable: false),
        detectedPhones: {
          ...structured.detectedPhones,
          ...regexPhones,
        }.toList(growable: false),
        urgencyKeywords: {
          ...structured.urgencyKeywords,
          ...result.urgencyKeywords,
        }.toList(growable: false),
      );
    }

    final technical = result.technical;
    final synthesisSource =
        technical?.synthesis ??
        result.technicalExplanation ??
        (looksLikeCouncilMarkdown(rawExplanation) ? rawExplanation : null);
    if (technical == null && synthesisSource == null) return null;

    final specialists = synthesisSource == null
        ? const <SpecialistAssessment>[]
        : parseSpecialistsFromSynthesis(
            synthesisSource,
            fallbackVerdict: verdict,
          );

    return Tier2AnalysisData(
      tierExecuted: specialists.isNotEmpty ? 2 : 1,
      leadModel: technical?.model ?? 'ScamShield Core',
      elapsedMs: technical?.elapsedMs,
      consensusRatio:
          computeSpecialistConsensus(
            specialists,
            technical?.aiVerdict ?? verdict,
          ) ??
          (technical?.consensus != null && !technical!.consensus!.contains('%')
              ? technical.consensus
              : null),
      aiVerdict: technical?.aiVerdict ?? verdict,
      finalSynthesis: technical?.synthesis,
      specialists: specialists,
      detectedUrls: regexLinks.toList(growable: false),
      detectedPhones: regexPhones.toList(growable: false),
      urgencyKeywords: result.urgencyKeywords,
    );
  }

  List<Tier2SignalItem> _buildSignals({
    required BuildContext context,
    required ({String type, String value})? matched,
    required bool redBlacklist,
    required bool isDirectoryWhitelist,
    required bool isCommunitySignal,
    required bool isCuratedOnly,
    required BrandIdentitySignal? brandIdentity,
    required List<String> allUrls,
    required bool isOfficialUrl,
    required List<String> allPhones,
    required bool isOfficialHotline,
    required List<String> allUrgencyKeywords,
    required num? score,
    required String verdict,
    required bool isDangerous,
    required bool isTrusted,
    required bool unknown,
    required bool technicalSummary,
    required String rawExplanation,
  }) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final roseBg = isDark ? const Color(0x2BF43F5E) : const Color(0x1AF43F5E);
    final roseFg = isDark ? const Color(0xFFFECDD3) : const Color(0xFF9F1239);
    final emeraldBg = isDark
        ? const Color(0x2910B981)
        : const Color(0x1A10B981);
    final emeraldFg = isDark
        ? const Color(0xFFA7F3D0)
        : const Color(0xFF065F46);
    final amberBg = isDark ? const Color(0x2BF59E0B) : const Color(0x1FF59E0B);
    final amberFg = isDark ? const Color(0xFFFDE68A) : const Color(0xFF78350F);

    final aiDescription = !technicalSummary && rawExplanation.isNotEmpty
        ? rawExplanation
        : unknown
        ? 'Chưa đủ độ chắc chắn để khẳng định — nên xác minh độc lập.'
        : isDangerous
        ? 'Cấu trúc ngôn ngữ tương đồng cao với các kịch bản lừa đảo đã ghi nhận.'
        : verdict == 'SUSPICIOUS'
        ? 'Phát hiện một số dấu hiệu bất thường cần kiểm chứng thêm.'
        : 'Ngữ cảnh bình thường, không phát hiện yếu tố đe dọa hay trục lợi.';

    return [
      Tier2SignalItem(
        title: 'Đối chiếu tài nguyên an toàn & cảnh báo',
        description: redBlacklist && matched != null
            ? 'Trùng khớp danh sách cảnh báo (${matched.value}).'
            : isDirectoryWhitelist
            ? 'Trùng khớp tài nguyên tổ chức / ngân hàng chính thức đã xác minh.'
            : isCommunitySignal
            ? 'Chưa nằm trong Blacklist xác minh, nhưng có phản ánh tham khảo từ nguồn cộng đồng (chưa xác minh).'
            : matched != null
            ? matched.value
            : isCuratedOnly
            ? 'Chưa có trong danh sách cảnh báo lẫn tài nguyên xác minh (loại này chỉ tra cứu tài nguyên, không dùng AI).'
            : 'Chưa nằm trong danh sách đen quốc gia và không thuộc tài nguyên cổng chính thức.',
        dotTone: redBlacklist
            ? Tier2SignalDotTone.danger
            : isDirectoryWhitelist
            ? Tier2SignalDotTone.safe
            : isCommunitySignal
            ? Tier2SignalDotTone.warning
            : Tier2SignalDotTone.neutral,
        statusBadge: redBlacklist
            ? 'Cảnh báo'
            : isDirectoryWhitelist
            ? 'Đã xác minh'
            : isCommunitySignal
            ? 'Cảnh báo cộng đồng'
            : matched != null
            ? 'Có đối tượng khớp'
            : 'Chưa ghi nhận',
      ),
      if (!isCuratedOnly && (allUrls.isNotEmpty || allPhones.isNotEmpty))
        Tier2SignalItem(
          title: 'Liên kết & số điện thoại trích xuất',
          description: '',
          dotTone: allUrls.isNotEmpty && !isOfficialUrl
              ? Tier2SignalDotTone.danger
              : Tier2SignalDotTone.warning,
          statusBadge: '${allUrls.length + allPhones.length} mục',
          extraWidget: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (allUrls.isNotEmpty)
                Wrap(
                  spacing: 6,
                  runSpacing: 4,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 7,
                        vertical: 3,
                      ),
                      decoration: BoxDecoration(
                        color: isOfficialUrl ? emeraldBg : roseBg,
                        borderRadius: BorderRadius.circular(6),
                      ),
                      child: Text(
                        allUrls.join(', '),
                        style: TextStyle(
                          fontSize: 11.5,
                          fontFamily: 'monospace',
                          fontWeight: FontWeight.w600,
                          color: isOfficialUrl ? emeraldFg : roseFg,
                        ),
                      ),
                    ),
                    Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(
                          isOfficialUrl
                              ? Icons.check_rounded
                              : Icons.close_rounded,
                          size: 14,
                          color: isOfficialUrl ? emeraldFg : roseFg,
                        ),
                        const SizedBox(width: 2),
                        Text(
                          isOfficialUrl
                              ? 'Tên miền chính thống'
                              : 'Chưa chứng thực',
                          style: TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w700,
                            color: isOfficialUrl ? emeraldFg : roseFg,
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              if (allPhones.isNotEmpty) ...[
                if (allUrls.isNotEmpty) const SizedBox(height: 6),
                Wrap(
                  spacing: 6,
                  runSpacing: 4,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 7,
                        vertical: 3,
                      ),
                      decoration: BoxDecoration(
                        color: isOfficialHotline ? emeraldBg : amberBg,
                        borderRadius: BorderRadius.circular(6),
                      ),
                      child: Text(
                        allPhones.join(', '),
                        style: TextStyle(
                          fontSize: 11.5,
                          fontFamily: 'monospace',
                          fontWeight: FontWeight.w600,
                          color: isOfficialHotline ? emeraldFg : amberFg,
                        ),
                      ),
                    ),
                    Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(
                          isOfficialHotline
                              ? Icons.check_rounded
                              : Icons.warning_amber_rounded,
                          size: 14,
                          color: isOfficialHotline ? emeraldFg : amberFg,
                        ),
                        const SizedBox(width: 2),
                        Text(
                          isOfficialHotline
                              ? 'Tổng đài chính thức'
                              : 'Đầu số cá nhân',
                          style: TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w700,
                            color: isOfficialHotline ? emeraldFg : amberFg,
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ],
            ],
          ),
        ),
      if (!isCuratedOnly)
        Tier2SignalItem(
          title: 'Phân tích ngữ cảnh & ngôn ngữ AI',
          description: aiDescription,
          dotTone: isDangerous
              ? Tier2SignalDotTone.danger
              : verdict == 'SUSPICIOUS'
              ? Tier2SignalDotTone.warning
              : isTrusted
              ? Tier2SignalDotTone.safe
              : Tier2SignalDotTone.neutral,
          statusBadge: score == null ? null : '${score.round()}/100',
          badgeTone: Tier2SignalDotTone.neutral,
          extraWidget: allUrgencyKeywords.isEmpty
              ? null
              : Wrap(
                  spacing: 6,
                  runSpacing: 6,
                  children: [
                    for (final kw in allUrgencyKeywords)
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 8,
                          vertical: 3,
                        ),
                        decoration: BoxDecoration(
                          color: roseBg,
                          borderRadius: BorderRadius.circular(6),
                        ),
                        child: Text(
                          '“$kw”',
                          style: TextStyle(
                            fontSize: 11.5,
                            fontWeight: FontWeight.w600,
                            color: roseFg,
                          ),
                        ),
                      ),
                  ],
                ),
        ),
      if (!isCuratedOnly && brandIdentity != null)
        Tier2SignalItem(
          title: brandIdentity.senderHeader != null
              ? '${brandIdentity.isRegisteredBrandname ? 'Đầu số thương hiệu' : 'Số gửi chưa định danh'} (${brandIdentity.senderHeader})'
              : (brandIdentity.isRegisteredBrandname
                    ? 'Đầu số thương hiệu'
                    : 'Số gửi chưa định danh'),
          description: brandIdentity.isRegisteredBrandname
              ? 'Đầu số đã được nhà mạng tại Việt Nam định danh chính thức.'
              : 'Không phải đầu số thương hiệu chính thức của ngân hàng hay cơ quan nhà nước.',
          dotTone: brandIdentity.isRegisteredBrandname
              ? Tier2SignalDotTone.safe
              : Tier2SignalDotTone.warning,
          statusBadge: brandIdentity.isRegisteredBrandname
              ? 'Đã định danh'
              : 'Chưa định danh',
        ),
    ];
  }
}

class _ProvenanceStrip extends StatelessWidget {
  const _ProvenanceStrip({
    required this.label,
    required this.icon,
    required this.elapsedMs,
    required this.cacheBadgeLabel,
    required this.isTier2,
  });

  final String label;
  final IconData icon;
  final int? elapsedMs;
  final String? cacheBadgeLabel;
  final bool isTier2;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final isDark = theme.brightness == Brightness.dark;
    final iconColor = isTier2
        ? (isDark ? const Color(0xFF38BDF8) : const Color(0xFF0284C7))
        : (isDark ? const Color(0xFFFBBF24) : const Color(0xFFD97706));

    return Container(
      key: const Key('scam_check_provenance_strip'),
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
      decoration: BoxDecoration(
        color: colors.surfaceContainerLow,
        border: Border(bottom: BorderSide(color: colors.outlineVariant)),
      ),
      child: Row(
        children: [
          Expanded(
            child: Wrap(
              spacing: 6,
              runSpacing: 4,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(icon, size: 14, color: iconColor),
                    const SizedBox(width: 5),
                    Flexible(
                      child: Text(
                        label,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.labelSmall?.copyWith(
                          color: colors.onSurface,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                  ],
                ),
                if (cacheBadgeLabel != null)
                  Container(
                    key: const Key('scam_check_cache_badge'),
                    padding: const EdgeInsets.symmetric(
                      horizontal: 6,
                      vertical: 2,
                    ),
                    decoration: BoxDecoration(
                      color: isDark
                          ? const Color(0x296366F1)
                          : const Color(0x1A6366F1),
                      borderRadius: BorderRadius.circular(5),
                      border: Border.all(
                        color: isDark
                            ? const Color(0x4D818CF8)
                            : const Color(0x406366F1),
                      ),
                    ),
                    child: Text(
                      cacheBadgeLabel!,
                      style: theme.textTheme.labelSmall?.copyWith(
                        color: isDark
                            ? const Color(0xFFC7D2FE)
                            : const Color(0xFF3730A3),
                        fontWeight: FontWeight.w600,
                        fontSize: 11,
                      ),
                    ),
                  ),
              ],
            ),
          ),
          if (elapsedMs != null && elapsedMs! > 0) ...[
            const SizedBox(width: 8),
            Text(
              '~${elapsedMs}ms',
              style: theme.textTheme.labelSmall?.copyWith(
                color: colors.onSurfaceVariant,
                fontFamily: 'monospace',
                fontFeatures: const [FontFeature.tabularFigures()],
              ),
            ),
          ],
        ],
      ),
    );
  }
}

class _DualMetricsSection extends StatelessWidget {
  const _DualMetricsSection({
    required this.score,
    required this.riskZoneLabel,
    required this.confidencePct,
    required this.accent,
  });

  final num? score;
  final String riskZoneLabel;
  final int? confidencePct;
  final Color accent;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final isDark = theme.brightness == Brightness.dark;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 14),
      decoration: BoxDecoration(
        color: isDark
            ? colors.surfaceContainerLow
            : colors.surfaceContainerLowest,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(
          color: colors.outlineVariant.withValues(alpha: isDark ? 0.55 : 0.7),
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          if (score != null)
            _RiskScore(score: score!, zoneLabel: riskZoneLabel, accent: accent),
          if (confidencePct != null) ...[
            if (score != null) const SizedBox(height: 10),
            Container(
              key: const Key('scam_check_confidence_pill'),
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 5),
              decoration: BoxDecoration(
                color: colors.surfaceContainerLow,
                borderRadius: BorderRadius.circular(999),
                border: Border.all(color: colors.outlineVariant),
              ),
              child: Text.rich(
                TextSpan(
                  children: [
                    TextSpan(
                      text: 'Độ tin cậy AI: ',
                      style: TextStyle(color: colors.onSurfaceVariant),
                    ),
                    TextSpan(
                      text: '$confidencePct%',
                      style: TextStyle(
                        fontWeight: FontWeight.w800,
                        color: colors.onSurface,
                        fontFeatures: const [FontFeature.tabularFigures()],
                      ),
                    ),
                  ],
                ),
                style: theme.textTheme.labelMedium,
              ),
            ),
            const SizedBox(height: 6),
            Text(
              'Điểm rủi ro: mức độ nguy hiểm · Độ tin cậy AI: mức chắc chắn của kết luận',
              textAlign: TextAlign.center,
              style: theme.textTheme.bodySmall?.copyWith(
                color: colors.onSurfaceVariant,
                fontSize: 11.5,
                height: 1.35,
              ),
            ),
          ],
        ],
      ),
    );
  }
}

class _BankEmergencyHotlineCard extends StatelessWidget {
  const _BankEmergencyHotlineCard({
    required this.bankName,
    required this.hotline,
  });

  final String bankName;
  final String hotline;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final bg = isDark ? const Color(0x2BF43F5E) : const Color(0x14E11D48);
    final border = isDark ? const Color(0x55FB7185) : const Color(0x45E11D48);
    final fg = isDark ? const Color(0xFFFECDD3) : const Color(0xFF9F1239);

    return Material(
      color: bg,
      borderRadius: BorderRadius.circular(12),
      child: InkWell(
        key: const Key('scam_check_bank_hotline_button'),
        borderRadius: BorderRadius.circular(12),
        onTap: () async {
          await Clipboard.setData(ClipboardData(text: hotline));
          if (!context.mounted) return;
          final messenger = ScaffoldMessenger.maybeOf(context);
          messenger
            ?..hideCurrentSnackBar()
            ..showSnackBar(
              SnackBar(
                content: Text('Đã sao chép tổng đài $bankName: $hotline'),
              ),
            );
        },
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(12),
            border: Border.all(color: border),
          ),
          child: Row(
            children: [
              Icon(Icons.phone_in_talk_rounded, size: 18, color: fg),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Tổng đài chính thức $bankName',
                      style: theme.textTheme.labelMedium?.copyWith(
                        color: fg,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      hotline,
                      style: theme.textTheme.titleSmall?.copyWith(
                        color: fg,
                        fontFamily: 'monospace',
                        fontWeight: FontWeight.w800,
                        fontFeatures: const [FontFeature.tabularFigures()],
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              Icon(Icons.copy_rounded, size: 16, color: fg),
            ],
          ),
        ),
      ),
    );
  }
}

class _RiskScore extends StatelessWidget {
  const _RiskScore({
    required this.score,
    required this.zoneLabel,
    required this.accent,
  });

  final num score;
  final String zoneLabel;
  final Color accent;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final isDark = theme.brightness == Brightness.dark;
    final clampedScore = score.clamp(0, 100).round();
    final targetRatio = (clampedScore / 100.0).clamp(0.03, 1.0);
    final disableAnimations =
        MediaQuery.maybeDisableAnimationsOf(context) ?? false;
    final trackColor = isDark
        ? colors.outlineVariant.withValues(alpha: 0.45)
        : colors.outlineVariant.withValues(alpha: 0.55);

    return Semantics(
      label: 'Điểm rủi ro',
      value: '$clampedScore trên 100 · $zoneLabel',
      excludeSemantics: true,
      child: TweenAnimationBuilder<double>(
        tween: Tween<double>(begin: disableAnimations ? 1.0 : 0.0, end: 1.0),
        duration: disableAnimations
            ? Duration.zero
            : const Duration(milliseconds: 560),
        curve: Curves.easeOutCubic,
        builder: (context, t, _) {
          final currentRatio = (targetRatio * t).clamp(0.0, 1.0);
          final displayScore = (clampedScore * t).round();
          return Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              SizedBox(
                width: 152,
                height: 86,
                child: Stack(
                  alignment: Alignment.bottomCenter,
                  clipBehavior: Clip.none,
                  children: [
                    Positioned(
                      top: 2,
                      child: IgnorePointer(
                        child: Container(
                          width: 132,
                          height: 82,
                          decoration: BoxDecoration(
                            gradient: RadialGradient(
                              colors: [
                                accent.withValues(alpha: isDark ? 0.22 : 0.14),
                                accent.withValues(alpha: 0.0),
                              ],
                              stops: const [0.0, 0.72],
                            ),
                          ),
                        ),
                      ),
                    ),
                    CustomPaint(
                      key: const Key('scam_check_risk_arc_gauge'),
                      size: const Size(152, 86),
                      painter: _RiskArcGaugePainter(
                        ratio: currentRatio,
                        activeColor: accent,
                        trackColor: trackColor,
                        strokeWidth: 9.0,
                      ),
                    ),
                    Positioned(
                      bottom: 4,
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        crossAxisAlignment: CrossAxisAlignment.baseline,
                        textBaseline: TextBaseline.alphabetic,
                        children: [
                          Text(
                            '$displayScore',
                            style: theme.textTheme.headlineMedium?.copyWith(
                              color: accent,
                              fontWeight: FontWeight.w800,
                              height: 1.0,
                              letterSpacing: -0.8,
                              fontFeatures: const [
                                FontFeature.tabularFigures(),
                              ],
                            ),
                          ),
                          const SizedBox(width: 2),
                          Text(
                            '/100',
                            style: theme.textTheme.labelMedium?.copyWith(
                              color: colors.onSurfaceVariant,
                              fontWeight: FontWeight.w600,
                              fontFeatures: const [
                                FontFeature.tabularFigures(),
                              ],
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 6),
              Text.rich(
                TextSpan(
                  children: [
                    TextSpan(
                      text: 'Điểm rủi ro · ',
                      style: TextStyle(
                        color: colors.onSurfaceVariant,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    TextSpan(
                      text: zoneLabel,
                      style: TextStyle(
                        color: accent,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ],
                ),
                textAlign: TextAlign.center,
                style: theme.textTheme.labelLarge,
              ),
            ],
          );
        },
      ),
    );
  }
}

class _RiskArcGaugePainter extends CustomPainter {
  const _RiskArcGaugePainter({
    required this.ratio,
    required this.activeColor,
    required this.trackColor,
    required this.strokeWidth,
  });

  final double ratio;
  final Color activeColor;
  final Color trackColor;
  final double strokeWidth;

  @override
  void paint(Canvas canvas, Size size) {
    final radius = math.min(
      (size.width - strokeWidth) / 2,
      size.height - strokeWidth,
    );
    final center = Offset(size.width / 2, size.height - strokeWidth / 2 - 2);
    final rect = Rect.fromCircle(center: center, radius: radius);

    final trackPaint = Paint()
      ..color = trackColor
      ..style = PaintingStyle.stroke
      ..strokeWidth = strokeWidth
      ..strokeCap = StrokeCap.round
      ..isAntiAlias = true;

    canvas.drawArc(rect, math.pi, math.pi, false, trackPaint);

    if (ratio > 0) {
      final activePaint = Paint()
        ..color = activeColor
        ..style = PaintingStyle.stroke
        ..strokeWidth = strokeWidth
        ..strokeCap = StrokeCap.round
        ..isAntiAlias = true;
      canvas.drawArc(
        rect,
        math.pi,
        math.pi * ratio.clamp(0.0, 1.0),
        false,
        activePaint,
      );
    }
  }

  @override
  bool shouldRepaint(_RiskArcGaugePainter oldDelegate) {
    return oldDelegate.ratio != ratio ||
        oldDelegate.activeColor != activeColor ||
        oldDelegate.trackColor != trackColor ||
        oldDelegate.strokeWidth != strokeWidth;
  }
}

class _SectionHeading extends StatelessWidget {
  const _SectionHeading({
    required this.icon,
    required this.title,
    required this.color,
  });

  final IconData icon;
  final String title;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        Icon(icon, size: 18, color: color),
        const SizedBox(width: 7),
        Expanded(
          child: Text(
            title,
            style: Theme.of(
              context,
            ).textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w800),
          ),
        ),
      ],
    );
  }
}

class _PlainParagraph extends StatelessWidget {
  const _PlainParagraph({required this.text, required this.style});

  final String text;
  final TextStyle? style;

  @override
  Widget build(BuildContext context) {
    final cleaned = text.replaceAll('**', '').trim();
    return Text(cleaned, style: style?.copyWith(height: 1.36));
  }
}

class _ResultFollowUp extends StatelessWidget {
  const _ResultFollowUp({
    required this.appeal,
    required this.showHint,
    required this.primary,
    required this.onPressed,
    required this.onCopySummary,
  });

  final bool appeal;
  final bool showHint;
  final bool primary;
  final VoidCallback? onPressed;
  final VoidCallback onCopySummary;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final label = appeal ? 'Khiếu nại' : 'Gửi báo cáo';
    final icon = Icon(appeal ? Icons.gavel_outlined : Icons.note_add_outlined);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const SizedBox(height: 6),
        if (onPressed != null)
          Row(
            children: [
              Expanded(
                child: primary
                    ? FilledButton.icon(
                        style: FilledButton.styleFrom(
                          minimumSize: const Size(0, 40),
                        ),
                        onPressed: onPressed,
                        icon: icon,
                        label: Text(label),
                      )
                    : OutlinedButton.icon(
                        style: OutlinedButton.styleFrom(
                          minimumSize: const Size(0, 40),
                        ),
                        onPressed: onPressed,
                        icon: icon,
                        label: Text(label),
                      ),
              ),
              const SizedBox(width: 8),
              Tooltip(
                message: 'Sao chép tóm tắt',
                child: OutlinedButton(
                  key: const Key('scam_check_share_summary_button'),
                  style: OutlinedButton.styleFrom(
                    minimumSize: const Size(40, 40),
                    padding: const EdgeInsets.symmetric(horizontal: 10),
                  ),
                  onPressed: onCopySummary,
                  child: const Icon(Icons.share_outlined, size: 18),
                ),
              ),
            ],
          )
        else
          OutlinedButton.icon(
            key: const Key('scam_check_share_summary_button'),
            style: OutlinedButton.styleFrom(minimumSize: const Size(0, 40)),
            onPressed: onCopySummary,
            icon: const Icon(Icons.share_outlined, size: 18),
            label: const Text('Sao chép tóm tắt'),
          ),
        if (showHint) ...[
          const SizedBox(height: 6),
          DecoratedBox(
            decoration: BoxDecoration(
              color: colors.surfaceContainerLow,
              border: Border.all(color: colors.outlineVariant),
              borderRadius: BorderRadius.circular(12),
            ),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Icon(Icons.info_outline, size: 18, color: colors.primary),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text.rich(
                      TextSpan(
                        children: [
                          TextSpan(
                            text: appeal
                                ? 'Bạn là chủ sở hữu hợp pháp của chỉ số này? '
                                : 'Bạn có muốn gửi báo cáo? ',
                            style: const TextStyle(fontWeight: FontWeight.w700),
                          ),
                          TextSpan(
                            text: appeal
                                ? 'Hãy chọn Khiếu nại và đính kèm bằng chứng xác thực để được xem xét gỡ khỏi danh sách cảnh báo.'
                                : 'Nếu có dấu hiệu đáng ngờ, hãy chọn Gửi báo cáo và đính kèm bằng chứng để được kiểm duyệt.',
                          ),
                        ],
                      ),
                      style: theme.textTheme.bodySmall?.copyWith(height: 1.32),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ],
      ],
    );
  }
}
