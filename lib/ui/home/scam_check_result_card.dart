import 'package:flutter/material.dart';

import '../../data/services/scam_check_service.dart';
import 'scam_check_phone_warning.dart';
import 'scam_check_validation.dart';

class ScamCheckResultCard extends StatelessWidget {
  const ScamCheckResultCard({
    super.key,
    required this.result,
    required this.inputLabel,
    this.checkedPhone,
    this.checkedMessage,
    this.onReport,
    this.onAppeal,
  });

  final ScamCheckResult result;
  final String inputLabel;
  final String? checkedPhone;
  final String? checkedMessage;
  final VoidCallback? onReport;
  final VoidCallback? onAppeal;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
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
        theme.brightness == Brightness.dark
            ? Colors.amber.shade300
            : Colors.brown.shade700,
      ),
      'LOW_RISK' ||
      'SAFE' => ('Rủi ro thấp', Icons.verified_user_outlined, colors.primary),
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
    final steps = {
      if (guidance.isNotEmpty && guidance != explanation)
        ...guidance
            .replaceFirst(
              ', không làm theo hướng dẫn đe dọa và không cung cấp',
              '. Không làm theo hướng dẫn đe dọa. Không cung cấp',
            )
            .split(RegExp(r'(?<=[.!?])\s+(?=[\p{Lu}])|\r?\n+', unicode: true))
            .map((step) => step.trim())
            .where((step) => step.isNotEmpty),
      ...result.recommendations.where((step) => step != explanation),
      if (technicalSummary &&
          guidance.isEmpty &&
          result.recommendations.isEmpty &&
          verdict == 'UNKNOWN')
        'Hãy kiểm chứng qua kênh chính thức trước khi làm theo yêu cầu trong nội dung này.',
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
    final technicalDetails = <String>{
      if (result.technical?.synthesis == null) ...[
        if (technicalSummary) rawExplanation,
        if (result.technicalExplanation case final detail?)
          if (detail.trim().isNotEmpty && detail.trim() != explanation)
            detail.trim(),
      ],
    };
    final hasEvidence =
        warningPhone != null ||
        explanation.isNotEmpty ||
        result.urgencyKeywords.isNotEmpty;
    final message = checkedMessage;
    final indicators = message == null
        ? const <String>{}
        : scamCheckMessageSignals(message).map((match) => match[0]!).toSet();
    final links = indicators.where(
      (value) => parseScamCheckLink(value) != null,
    );
    final matchedLink =
        matched != null && (matched.type == 'URL' || matched.type == 'DOMAIN')
        ? parseScamCheckLink(matched.value)
        : null;
    final isTrusted = const {'SAFE', 'LOW_RISK', 'WHITELIST'}.contains(verdict);
    final unverifiedLinks = links.where((value) {
      final link = parseScamCheckLink(value);
      return !isTrusted ||
          matchedLink == null ||
          (matched?.type == 'DOMAIN'
              ? link?.host != matchedLink.host
              : link != matchedLink);
    }).toSet();
    final hasDetails =
        message != null ||
        steps.isNotEmpty ||
        hasEvidence ||
        technicalDetails.isNotEmpty ||
        result.technical != null;

    final evidence = <Widget>[
      if (hasEvidence) ...[
        _SectionHeading(
          icon: Icons.manage_search,
          title: result.urgencyKeywords.isEmpty
              ? 'Vì sao có kết quả này?'
              : 'Dấu hiệu nhận biết',
          color: colors.primary,
        ),
        if (explanation.isNotEmpty)
          for (final paragraph
              in redBlacklist ? explanation.split('\n') : [explanation]) ...[
            const SizedBox(height: 8),
            _ResultText(text: paragraph, style: theme.textTheme.bodyMedium),
          ],
        if (result.urgencyKeywords.isNotEmpty) ...[
          const SizedBox(height: 8),
          Text(
            'Cụm từ tạo cảm giác gấp gáp',
            style: theme.textTheme.labelMedium?.copyWith(
              color: colors.onSurfaceVariant,
            ),
          ),
          const SizedBox(height: 6),
          Wrap(
            spacing: 6,
            runSpacing: 6,
            children: [
              for (final keyword in result.urgencyKeywords)
                DecoratedBox(
                  decoration: BoxDecoration(
                    color: colors.secondaryContainer,
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 9,
                      vertical: 5,
                    ),
                    child: Text(keyword, style: theme.textTheme.labelMedium),
                  ),
                ),
            ],
          ),
        ],
      ],
    ];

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
                  padding: const EdgeInsets.all(16),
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
                          title: 'Bạn nên làm gì?',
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
                                  child: _ResultText(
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
                        ...evidence,
                      ],
                      if (message != null && message.isNotEmpty) ...[
                        if (steps.isNotEmpty || warningPhone != null)
                          const Divider(height: 24),
                        _CheckedMessage(message: message, accent: accent),
                        if (unverifiedLinks.isNotEmpty) ...[
                          const SizedBox(height: 8),
                          _LinkNotice(links: unverifiedLinks),
                        ],
                      ],
                      if (warningPhone == null && message != null) ...[
                        const SizedBox(height: 16),
                        _AnalysisPanel(
                          key: ObjectKey(result),
                          details: technicalDetails,
                          technical: result.technical,
                          experts: _readExpertOpinions(
                            result.technicalExplanation ?? rawExplanation,
                          ),
                          signals: [
                            _SignalRow(
                              icon: Icons.fact_check_outlined,
                              title: 'Đối chiếu tài nguyên an toàn và cảnh báo',
                              description: matched == null
                                  ? 'Chưa nằm trong danh sách cảnh báo và không thuộc tài nguyên chính thức.'
                                  : matched.value,
                              tone: redBlacklist
                                  ? _SignalTone.warning
                                  : _SignalTone.monochrome,
                              status: matched == null
                                  ? 'Chưa ghi nhận'
                                  : redBlacklist
                                  ? 'Trong danh sách cảnh báo'
                                  : 'Có đối tượng khớp',
                            ),
                            if (indicators.isNotEmpty)
                              _SignalRow(
                                icon: Icons.link_rounded,
                                tone: _SignalTone.info,
                                title: 'Liên kết và số điện thoại trích xuất',
                                status: '${indicators.length} mục',
                                description: '',
                                children: [
                                  for (final value in indicators)
                                    Padding(
                                      padding: const EdgeInsets.only(top: 6),
                                      child: Wrap(
                                        spacing: 8,
                                        runSpacing: 4,
                                        crossAxisAlignment:
                                            WrapCrossAlignment.center,
                                        children: [
                                          _SignalBadge(
                                            label: value,
                                            tone:
                                                unverifiedLinks.contains(value)
                                                ? _SignalTone.warning
                                                : _SignalTone.neutral,
                                          ),
                                          if (unverifiedLinks.contains(value))
                                            Text(
                                              '× Chưa chứng thực',
                                              style: theme.textTheme.labelMedium
                                                  ?.copyWith(
                                                    color: colors.error,
                                                    fontWeight: FontWeight.w700,
                                                  ),
                                            ),
                                        ],
                                      ),
                                    ),
                                ],
                              ),
                            _SignalRow(
                              icon: Icons.analytics_outlined,
                              tone: _SignalTone.pending,
                              title: 'Phân tích ngữ cảnh và ngôn ngữ AI',
                              status: score == null
                                  ? 'Chưa có điểm rủi ro'
                                  : '${score.round()}/100',
                              description:
                                  !technicalSummary && rawExplanation.isNotEmpty
                                  ? rawExplanation
                                  : '',
                            ),
                          ],
                        ),
                      ],
                      if (message == null &&
                          warningPhone == null &&
                          (technicalDetails.isNotEmpty ||
                              result.technical != null)) ...[
                        if (steps.isNotEmpty || hasEvidence || message != null)
                          const Divider(height: 22),
                        ExpansionTile(
                          tilePadding: EdgeInsets.zero,
                          minTileHeight: 44,
                          childrenPadding: const EdgeInsets.only(top: 4),
                          shape: const Border(),
                          collapsedShape: const Border(),
                          leading: Icon(
                            Icons.notes_rounded,
                            size: 20,
                            color: colors.onSurfaceVariant,
                          ),
                          title: Text(
                            'Chi tiết phân tích',
                            style: theme.textTheme.titleSmall?.copyWith(
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                          expandedCrossAxisAlignment:
                              CrossAxisAlignment.stretch,
                          children: [
                            if (result.technical case final technical?)
                              _TechnicalSummary(data: technical),
                            for (final detail in technicalDetails)
                              Padding(
                                padding: const EdgeInsets.only(bottom: 8),
                                child: _ResultText(
                                  text: detail,
                                  style: theme.textTheme.bodySmall,
                                  separated: true,
                                ),
                              ),
                          ],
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

class _ResultText extends StatelessWidget {
  const _ResultText({
    required this.text,
    required this.style,
    this.separated = false,
  });

  final String text;
  final TextStyle? style;
  final bool separated;

  @override
  Widget build(BuildContext context) {
    final marker = RegExp(r'^[-*•]\s+');
    final expertWithModel = RegExp(
      r'^(?:\*\*)?(Chuyên gia AI\s+.+?)\s*\(([^()\r\n]+)\)\s*(?:\*\*)?\s*:\s*(?:\*\*)?\s*(.*)$',
      caseSensitive: false,
    );
    final technicalHeader = RegExp(
      r'^(?:Độ tự tin của mô hình|Kết luận Đánh Giá Đa Chiều Từ AI|Tỷ lệ đồng thuận(?: điều chỉnh)?)\s*[:·–-]',
      caseSensitive: false,
    );
    final lines = text.split(RegExp(r'\r?\n')).map((line) => line.trim()).where(
      (line) {
        if (line.isEmpty) return false;
        return !separated ||
            !technicalHeader.hasMatch(
              line.replaceFirst(marker, '').replaceAll('**', ''),
            );
      },
    );

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (final line in lines) ...[
          if (separated && marker.hasMatch(line)) const Divider(height: 16),
          if ((separated
                  ? expertWithModel.firstMatch(line.replaceFirst(marker, ''))
                  : null)
              case final match?)
            _TechnicalExpert(
              title: match[1]!.trim(),
              model: match[2]!.trim(),
              detail: match[3]!.trim(),
              style: style,
            )
          else
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 3),
              child: Text.rich(
                TextSpan(
                  children: [
                    for (final part
                        in line
                            .replaceFirst(RegExp(r'^#{1,6}\s+'), '')
                            .replaceFirst(marker, separated ? '' : '• ')
                            .splitMapJoin(
                              RegExp(r'\*\*([^*]+)\*\*'),
                              onMatch: (match) => '\u0000${match[1]}\u0000',
                            )
                            .split('\u0000')
                            .indexed)
                      TextSpan(
                        text: part.$2,
                        style: part.$1.isOdd
                            ? const TextStyle(fontWeight: FontWeight.w700)
                            : null,
                      ),
                  ],
                ),
                style: style?.copyWith(height: 1.45),
              ),
            ),
        ],
      ],
    );
  }
}

class _TechnicalExpert extends StatelessWidget {
  const _TechnicalExpert({
    required this.title,
    required this.model,
    required this.detail,
    required this.style,
  });

  final String title;
  final String model;
  final String detail;
  final TextStyle? style;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final dark = theme.brightness == Brightness.dark;
    final (background, foreground, border) = switch (model.toLowerCase()) {
      final name when name.startsWith('gpt-') =>
        dark
            ? (
                const Color(0xFF102C45),
                const Color(0xFFBAE6FD),
                const Color(0xFF275472),
              )
            : (
                const Color(0xFFEAF6FF),
                const Color(0xFF075985),
                const Color(0xFFBAE6FD),
              ),
      final name when name.startsWith('deepseek-') =>
        dark
            ? (
                const Color(0xFF302047),
                const Color(0xFFE9D5FF),
                const Color(0xFF624580),
              )
            : (
                const Color(0xFFF4EDFF),
                const Color(0xFF6B21A8),
                const Color(0xFFE9D5FF),
              ),
      _ => (
        colors.surfaceContainerHighest,
        colors.onSurfaceVariant,
        colors.outlineVariant,
      ),
    };
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(title, style: style?.copyWith(fontWeight: FontWeight.w700)),
        const SizedBox(height: 5),
        DecoratedBox(
          decoration: BoxDecoration(
            color: background,
            border: Border.all(color: border),
            borderRadius: BorderRadius.circular(6),
          ),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
            child: Text(
              model,
              style: theme.textTheme.labelSmall?.copyWith(color: foreground),
            ),
          ),
        ),
        if (detail.isNotEmpty) ...[
          const SizedBox(height: 4),
          _ResultText(text: detail, style: style),
        ],
      ],
    );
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
              padding: const EdgeInsets.all(12),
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

class _CheckedMessage extends StatelessWidget {
  const _CheckedMessage({required this.message, required this.accent});

  final String message;
  final Color accent;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final matches = scamCheckMessageSignals(message).toList();
    final spans = <TextSpan>[];
    var end = 0;
    for (final match in matches) {
      spans.add(TextSpan(text: message.substring(end, match.start)));
      spans.add(
        TextSpan(
          text: match[0],
          style: TextStyle(
            backgroundColor: accent.withValues(alpha: 0.14),
            color: colors.onSurface,
            fontWeight: FontWeight.w700,
          ),
        ),
      );
      end = match.end;
    }
    spans.add(TextSpan(text: message.substring(end)));
    return ExpansionTile(
      tilePadding: EdgeInsets.zero,
      shape: const Border(),
      collapsedShape: const Border(),
      leading: Icon(Icons.message_outlined, color: colors.primary),
      title: Text(
        'Nội dung đã kiểm tra',
        style: theme.textTheme.titleSmall?.copyWith(
          fontWeight: FontWeight.w700,
        ),
      ),
      subtitle: Text(
        matches.isEmpty
            ? 'Xem lại tin nhắn gốc'
            : '${matches.length} đoạn chứa liên kết hoặc số điện thoại',
      ),
      children: [
        Container(
          width: double.infinity,
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(
            color: colors.surfaceContainerLow,
            border: Border.all(color: colors.outlineVariant),
            borderRadius: BorderRadius.circular(12),
          ),
          child: Text.rich(
            TextSpan(children: spans),
            style: theme.textTheme.bodyMedium?.copyWith(height: 1.5),
          ),
        ),
      ],
    );
  }
}

typedef _ExpertOpinion = ({String title, String detail});

List<_ExpertOpinion> _readExpertOpinions(String text) {
  final headings = RegExp(
    r'^\s*(?:[•*-]\s*)?(?:\*\*)?Chuyên gia AI\s+([^:\r\n]+):\s*(?:\*\*)?[ \t]*',
    caseSensitive: false,
    multiLine: true,
  ).allMatches(text).toList();
  return [
        for (var index = 0; index < headings.length; index++)
          (
            title: headings[index][1]!
                .replaceAll(RegExp(r'\*\*|\s*\([^)]*\)(?=\s*(?:\*\*)?$)'), '')
                .trim(),
            detail: text
                .substring(
                  headings[index].end,
                  index + 1 < headings.length
                      ? headings[index + 1].start
                      : text.length,
                )
                .trim(),
          ),
      ]
      .where((opinion) => opinion.title.isNotEmpty && opinion.detail.isNotEmpty)
      .toList();
}

class _ExpertTile extends StatelessWidget {
  const _ExpertTile({
    super.key,
    required this.expert,
    required this.initiallyExpanded,
  });

  final _ExpertOpinion expert;
  final bool initiallyExpanded;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final role = expert.title.toLowerCase();
    final (title, subtitle, icon, tone) = switch (role) {
      _ when role.contains('tài chính') => (
        'An ninh tài chính và dòng tiền',
        'Rà soát dấu hiệu liên quan đến giao dịch',
        Icons.account_balance_outlined,
        _SignalTone.info,
      ),
      _ when role.contains('tâm lý') => (
        'Tâm lý và kịch bản thao túng',
        'Nhận diện áp lực và ngôn ngữ dẫn dụ',
        Icons.psychology_outlined,
        _SignalTone.pending,
      ),
      _ when role.contains('phản biện') || role.contains('khách quan') => (
        'Phản biện và chống cảnh báo giả',
        'Xem xét bằng chứng và yếu tố giảm nhẹ',
        Icons.balance_rounded,
        _SignalTone.unrecorded,
      ),
      _ => (expert.title, null, Icons.psychology_outlined, _SignalTone.neutral),
    };
    final colors = theme.colorScheme;
    final (background, foreground) = _signalPalette(theme, tone);
    return ExpansionTile(
      initiallyExpanded: initiallyExpanded,
      tilePadding: EdgeInsets.zero,
      childrenPadding: const EdgeInsets.only(bottom: 12),
      shape: const Border(),
      collapsedShape: const Border(),
      leading: Container(
        width: 36,
        height: 36,
        decoration: BoxDecoration(
          color: background,
          borderRadius: BorderRadius.circular(9),
        ),
        child: Icon(icon, size: 19, color: foreground),
      ),
      title: Text(
        title,
        style: theme.textTheme.titleSmall?.copyWith(
          fontWeight: FontWeight.w700,
        ),
      ),
      subtitle: subtitle == null
          ? null
          : Text(
              subtitle,
              style: theme.textTheme.bodySmall?.copyWith(
                color: colors.onSurfaceVariant,
              ),
            ),
      expandedCrossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        DecoratedBox(
          decoration: BoxDecoration(
            color: colors.surfaceContainer,
            borderRadius: BorderRadius.circular(10),
          ),
          child: Padding(
            padding: const EdgeInsets.all(10),
            child: _ResultText(
              text: expert.detail,
              style: theme.textTheme.bodySmall,
            ),
          ),
        ),
      ],
    );
  }
}

enum _AnalysisTab { experts, signals, technical }

class _AnalysisPanel extends StatefulWidget {
  const _AnalysisPanel({
    super.key,
    required this.signals,
    required this.details,
    required this.technical,
    required this.experts,
  });

  final List<Widget> signals;
  final Set<String> details;
  final ScamCheckTechnical? technical;
  final List<_ExpertOpinion> experts;

  @override
  State<_AnalysisPanel> createState() => _AnalysisPanelState();
}

class _AnalysisPanelState extends State<_AnalysisPanel> {
  _AnalysisTab _selected = _AnalysisTab.signals;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final tabs = {
      if (widget.experts.isNotEmpty)
        _AnalysisTab.experts: 'Chuyên gia AI · ${widget.experts.length}',
      if (widget.signals.isNotEmpty)
        _AnalysisTab.signals: 'Tín hiệu · ${widget.signals.length}',
      if (widget.details.isNotEmpty || widget.technical != null)
        _AnalysisTab.technical: 'Kỹ thuật',
    };
    if (tabs.isEmpty) return const SizedBox.shrink();
    final selected = tabs.containsKey(_selected) ? _selected : tabs.keys.first;
    return DecoratedBox(
      decoration: BoxDecoration(
        color: colors.surfaceContainerLow,
        border: Border.all(color: colors.outlineVariant),
        borderRadius: BorderRadius.circular(14),
      ),
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (tabs.length > 1)
              SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: Row(
                  children: [
                    for (final tab in tabs.entries)
                      Padding(
                        padding: const EdgeInsets.only(right: 6),
                        child: ChoiceChip(
                          label: Text(tab.value),
                          selected: selected == tab.key,
                          showCheckmark: false,
                          onSelected: (_) =>
                              setState(() => _selected = tab.key),
                        ),
                      ),
                  ],
                ),
              )
            else
              Text(tabs.values.single, style: theme.textTheme.titleSmall),
            const Divider(height: 24),
            if (selected == _AnalysisTab.experts)
              for (final (index, expert) in widget.experts.indexed) ...[
                if (index > 0) const Divider(height: 1),
                _ExpertTile(
                  key: PageStorageKey((expert.title, index)),
                  expert: expert,
                  initiallyExpanded: index == 0,
                ),
              ]
            else if (selected == _AnalysisTab.technical) ...[
              if (widget.technical case final technical?)
                _TechnicalSummary(data: technical),
              for (final detail in widget.details)
                Padding(
                  padding: const EdgeInsets.only(bottom: 8),
                  child: _ResultText(
                    text: detail,
                    style: theme.textTheme.bodySmall,
                    separated: true,
                  ),
                ),
            ] else
              for (var index = 0; index < widget.signals.length; index++) ...[
                if (index > 0) const Divider(height: 20),
                widget.signals[index],
              ],
          ],
        ),
      ),
    );
  }
}

enum _SignalTone { neutral, monochrome, unrecorded, info, pending, warning }

class _SignalRow extends StatelessWidget {
  const _SignalRow({
    required this.icon,
    required this.title,
    required this.description,
    this.status,
    this.showStatusBadge = true,
    this.children = const [],
    this.tone = _SignalTone.neutral,
  });

  final IconData icon;
  final String title;
  final String description;
  final String? status;
  final bool showStatusBadge;
  final List<Widget> children;
  final _SignalTone tone;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Icon(icon, size: 20, color: colors.primary),
        const SizedBox(width: 10),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                title,
                style: theme.textTheme.titleSmall?.copyWith(
                  fontWeight: FontWeight.w700,
                ),
              ),
              if (showStatusBadge && status != null)
                Padding(
                  padding: const EdgeInsets.only(top: 6),
                  child: _SignalBadge(label: status!, tone: tone),
                ),
              if (!showStatusBadge && status != null)
                Padding(
                  padding: const EdgeInsets.only(top: 6),
                  child: Text(status!, style: theme.textTheme.labelMedium),
                ),
              if (description.isNotEmpty)
                Padding(
                  padding: const EdgeInsets.only(top: 4),
                  child: Text(
                    description,
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: colors.onSurfaceVariant,
                    ),
                  ),
                ),
              ...children,
            ],
          ),
        ),
      ],
    );
  }
}

class _LinkNotice extends StatelessWidget {
  const _LinkNotice({required this.links});

  final Set<String> links;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: colors.error.withValues(alpha: 0.08),
        border: Border.all(color: colors.error.withValues(alpha: 0.35)),
        borderRadius: BorderRadius.circular(12),
      ),
      child: _SignalRow(
        icon: Icons.warning_amber_rounded,
        title: 'Liên kết chưa chứng thực',
        status: links.join('\n'),
        showStatusBadge: false,
        description:
            'Đường dẫn nằm ngoài tài nguyên chính thức. Không nhấp vào hay dùng liên kết để nhập thông tin nhạy cảm.',
      ),
    );
  }
}

class _SignalBadge extends StatelessWidget {
  const _SignalBadge({required this.label, this.tone = _SignalTone.neutral});

  final String label;
  final _SignalTone tone;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final (background, foreground) = _signalPalette(theme, tone);
    return DecoratedBox(
      decoration: BoxDecoration(
        color: background,
        border: tone == _SignalTone.monochrome
            ? Border.all(color: foreground.withValues(alpha: 0.24))
            : null,
        borderRadius: BorderRadius.circular(6),
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
        child: Text(
          label,
          style: theme.textTheme.labelSmall?.copyWith(
            color: foreground,
            fontWeight: FontWeight.w700,
          ),
        ),
      ),
    );
  }
}

(Color, Color) _signalPalette(ThemeData theme, _SignalTone tone) {
  final colors = theme.colorScheme;
  return switch (tone) {
    _SignalTone.monochrome =>
      theme.brightness == Brightness.dark
          ? (Colors.black, Colors.white)
          : (Colors.white, Colors.black),
    _SignalTone.unrecorded =>
      theme.brightness == Brightness.dark
          ? (const Color(0xFF382C56), const Color(0xFFDBCFFF))
          : (const Color(0xFFEFE6FF), const Color(0xFF59478B)),
    _SignalTone.info =>
      theme.brightness == Brightness.dark
          ? (const Color(0xFF173A56), const Color(0xFFB6E1FF))
          : (const Color(0xFFDBEEFF), const Color(0xFF174D76)),
    _SignalTone.pending =>
      theme.brightness == Brightness.dark
          ? (const Color(0xFF483617), const Color(0xFFFFDA85))
          : (const Color(0xFFFFF1CF), const Color(0xFF694500)),
    _SignalTone.warning => (colors.errorContainer, colors.onErrorContainer),
    _SignalTone.neutral => (
      colors.surfaceContainerHighest,
      colors.onSurfaceVariant,
    ),
  };
}

class _TechnicalSummary extends StatelessWidget {
  const _TechnicalSummary({required this.data});

  final ScamCheckTechnical data;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final dark = theme.brightness == Brightness.dark;
    final skyInk = dark ? const Color(0xFFBAE6FD) : const Color(0xFF075985);
    final skySurface = dark ? const Color(0xFF0C344D) : const Color(0xFFEAF6FF);
    final verdict = data.aiVerdict?.toUpperCase();
    final (
      verdictLabel,
      verdictIcon,
      foreground,
      background,
    ) = switch (verdict) {
      'DANGEROUS' || 'SCAM_RISK' => (
        'Nguy cơ lừa đảo',
        Icons.gpp_bad_outlined,
        colors.onErrorContainer,
        colors.errorContainer,
      ),
      'SUSPICIOUS' => (
        'Có dấu hiệu đáng ngờ',
        Icons.warning_amber_rounded,
        colors.onSecondaryContainer,
        colors.secondaryContainer,
      ),
      'SAFE' || 'LOW_RISK' => (
        'Rủi ro thấp',
        Icons.verified_user_outlined,
        colors.onSecondaryContainer,
        colors.secondaryContainer,
      ),
      _ => (
        'Chưa đủ căn cứ',
        Icons.help_outline,
        colors.onSurfaceVariant,
        colors.surfaceContainerHighest,
      ),
    };
    final showConclusion =
        verdict != null || data.consensus != null || data.synthesis != null;

    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          DecoratedBox(
            decoration: BoxDecoration(
              color: colors.surface,
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: colors.outlineVariant),
            ),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12),
              child: Column(
                children: [
                  _TechnicalMetric(
                    icon: Icons.memory_rounded,
                    label: 'Mô hình thực thi',
                    value: data.model,
                  ),
                  const Divider(height: 1),
                  _TechnicalMetric(
                    icon: Icons.timer_outlined,
                    label: 'Thời gian phản hồi',
                    value: '${data.elapsedMs} ms',
                  ),
                ],
              ),
            ),
          ),
          if (showConclusion) ...[
            const SizedBox(height: 14),
            if (data.synthesis == null) ...[
              _SectionHeading(
                icon: Icons.description_outlined,
                title: 'Kết luận AI',
                color: colors.primary,
              ),
              const SizedBox(height: 8),
            ],
            Wrap(
              spacing: 8,
              runSpacing: 6,
              children: [
                if (verdict != null)
                  Chip(
                    avatar: Icon(verdictIcon, size: 16, color: foreground),
                    label: Text(verdictLabel),
                    labelStyle: TextStyle(color: foreground),
                    backgroundColor: background,
                    side: BorderSide.none,
                  ),
                if (data.consensus case final consensus?)
                  Chip(
                    avatar: Icon(
                      Icons.balance_rounded,
                      size: 16,
                      color: skyInk,
                    ),
                    label: Text('Đồng thuận: $consensus'),
                    labelStyle: TextStyle(color: skyInk),
                    backgroundColor: skySurface,
                    side: BorderSide.none,
                  ),
              ],
            ),
            if (data.synthesis case final synthesis?) ...[
              const SizedBox(height: 6),
              _ResultText(
                text: synthesis,
                separated: true,
                style: theme.textTheme.bodySmall?.copyWith(height: 1.5),
              ),
            ],
          ],
        ],
      ),
    );
  }
}

class _TechnicalMetric extends StatelessWidget {
  const _TechnicalMetric({
    required this.icon,
    required this.label,
    required this.value,
  });

  final IconData icon;
  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 10),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(icon, size: 18, color: colors.primary),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  label,
                  style: theme.textTheme.labelMedium?.copyWith(
                    color: colors.onSurfaceVariant,
                  ),
                ),
                const SizedBox(height: 3),
                Text(
                  value,
                  style: theme.textTheme.titleSmall?.copyWith(
                    fontWeight: FontWeight.w700,
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
