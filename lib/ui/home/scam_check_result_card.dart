import 'package:flutter/material.dart';

import '../../data/services/scam_check_service.dart';
import '../shared/annotated_sensitive_text.dart';
import '../shared/tier2_analysis_model.dart';
import '../shared/tier2_analysis_panel.dart';
import 'scam_check_phone_warning.dart';
import 'scam_check_validation.dart';

class ScamCheckResultCard extends StatelessWidget {
  const ScamCheckResultCard({
    super.key,
    required this.result,
    required this.inputLabel,
    this.checkedPhone,
    this.checkedMessage,
    this.isStale = false,
    this.onReport,
    this.onAppeal,
  });

  final ScamCheckResult result;
  final String inputLabel;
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
              ColoredBox(
                color: header,
                child: Padding(
                  padding: const EdgeInsets.all(16),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Container(
                            padding: const EdgeInsets.all(8),
                            decoration: BoxDecoration(
                              color: accent.withValues(alpha: 0.13),
                              borderRadius: BorderRadius.circular(10),
                            ),
                            child: Icon(icon, color: accent, size: 20),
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
                      const SizedBox(height: 10),
                      Text(
                        title,
                        style: theme.textTheme.titleLarge?.copyWith(
                          color: colors.onSurface,
                          fontWeight: FontWeight.w800,
                          height: 1.18,
                        ),
                      ),
                      if (scamType != null) ...[
                        const SizedBox(height: 8),
                        Text(
                          scamType,
                          style: theme.textTheme.bodyMedium?.copyWith(
                            color: headerAccent,
                            height: 1.35,
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
              ),
              if (score != null)
                Padding(
                  padding: EdgeInsets.fromLTRB(16, 12, 16, hasDetails ? 0 : 16),
                  child: _RiskScore(score: score, accent: accent),
                ),
              if (hasDetails)
                Padding(
                  padding: EdgeInsets.fromLTRB(
                    16,
                    16,
                    16,
                    action != null ? 0 : 16,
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
                            const SizedBox(height: 8),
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
              if (action != null)
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
                  child: _ResultFollowUp(
                    appeal: redBlacklist,
                    showHint: redBlacklist || unknown,
                    primary: primary,
                    onPressed: action,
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
      consensusRatio: technical?.consensus,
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
            : matched != null
            ? matched.value
            : 'Chưa nằm trong danh sách đen quốc gia và không thuộc tài nguyên cổng chính thức.',
        dotTone: redBlacklist
            ? Tier2SignalDotTone.danger
            : isDirectoryWhitelist
            ? Tier2SignalDotTone.safe
            : Tier2SignalDotTone.neutral,
        statusBadge: redBlacklist
            ? 'Cảnh báo'
            : isDirectoryWhitelist
            ? 'Đã xác minh'
            : matched != null
            ? 'Có đối tượng khớp'
            : 'Chưa ghi nhận',
      ),
      if (allUrls.isNotEmpty || allPhones.isNotEmpty)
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
    ];
  }
}

class _RiskScore extends StatelessWidget {
  const _RiskScore({required this.score, required this.accent});

  final num score;
  final Color accent;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    return Semantics(
      label: 'Điểm rủi ro',
      value: '${score.round()} trên 100',
      excludeSemantics: true,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Wrap(
            alignment: WrapAlignment.spaceBetween,
            crossAxisAlignment: WrapCrossAlignment.center,
            spacing: 12,
            runSpacing: 2,
            children: [
              Text('Điểm rủi ro', style: theme.textTheme.titleSmall),
              Text.rich(
                TextSpan(
                  text: '${score.round()}',
                  children: [
                    TextSpan(
                      text: ' / 100',
                      style: theme.textTheme.labelMedium?.copyWith(
                        color: colors.onSurfaceVariant,
                      ),
                    ),
                  ],
                ),
                style: theme.textTheme.headlineSmall?.copyWith(
                  color: accent,
                  fontWeight: FontWeight.w800,
                ),
              ),
            ],
          ),
          const SizedBox(height: 6),
          Row(
            children: [
              for (var segment = 0; segment < 5; segment++) ...[
                if (segment > 0) const SizedBox(width: 4),
                Expanded(
                  child: LinearProgressIndicator(
                    value: ((score - 20 * segment) / 20).clamp(0.0, 1.0),
                    minHeight: 5,
                    color: accent,
                    backgroundColor: colors.outlineVariant,
                    borderRadius: BorderRadius.circular(5),
                    stopIndicatorRadius: 0,
                    trackGap: 0,
                  ),
                ),
              ],
            ],
          ),
        ],
      ),
    );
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
    return Text(cleaned, style: style?.copyWith(height: 1.45));
  }
}

class _ResultFollowUp extends StatelessWidget {
  const _ResultFollowUp({
    required this.appeal,
    required this.showHint,
    required this.primary,
    required this.onPressed,
  });

  final bool appeal;
  final bool showHint;
  final bool primary;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final label = appeal ? 'Khiếu nại' : 'Gửi báo cáo';
    final icon = Icon(appeal ? Icons.gavel_outlined : Icons.note_add_outlined);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const SizedBox(height: 12),
        if (primary)
          FilledButton.icon(
            style: FilledButton.styleFrom(minimumSize: const Size(0, 48)),
            onPressed: onPressed,
            icon: icon,
            label: Text(label),
          )
        else
          OutlinedButton.icon(
            style: OutlinedButton.styleFrom(minimumSize: const Size(0, 48)),
            onPressed: onPressed,
            icon: icon,
            label: Text(label),
          ),
        if (showHint) ...[
          const SizedBox(height: 10),
          DecoratedBox(
            decoration: BoxDecoration(
              color: colors.surfaceContainerLow,
              border: Border.all(color: colors.outlineVariant),
              borderRadius: BorderRadius.circular(12),
            ),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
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
                      style: theme.textTheme.bodySmall?.copyWith(height: 1.45),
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
