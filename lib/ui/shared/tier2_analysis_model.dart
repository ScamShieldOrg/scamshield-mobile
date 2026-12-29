import 'package:flutter/foundation.dart';

enum SpecialistRole { finance, psycho, defender, other }

enum SpecialistStance { scam, suspicious, benign }

enum HighlightCategory {
  credential,
  financial,
  impersonation,
  linkOrContact,
  urgency,
  manipulation,
}

enum HighlightSeverity { danger, warning, info }

const Map<SpecialistRole, ({String title, String subtitle})>
_specialistRoleMeta = {
  SpecialistRole.finance: (
    title: 'An ninh Tài chính & Dòng tiền',
    subtitle: 'Rà soát tài khoản thụ hưởng & liên kết ngân hàng',
  ),
  SpecialistRole.psycho: (
    title: 'Tâm lý & Kịch bản thao túng',
    subtitle: 'Phân tích áp lực cảm xúc & ngôn ngữ dẫn dụ',
  ),
  SpecialistRole.defender: (
    title: 'Phản biện & Chống cảnh báo giả',
    subtitle: 'Kiểm định góc nhìn khách quan & yếu tố giảm nhẹ',
  ),
  SpecialistRole.other: (
    title: 'Chuyên gia phân tích AI',
    subtitle: 'Đánh giá ngữ cảnh & dấu hiệu bổ sung',
  ),
};

const Map<SpecialistStance, String> _specialistStanceLabels = {
  SpecialistStance.scam: 'Cảnh báo lừa đảo',
  SpecialistStance.suspicious: 'Đáng ngờ',
  SpecialistStance.benign: 'Góc nhìn giảm nhẹ',
};

const Map<HighlightCategory, ({String label, String defaultReason})>
_highlightCategoryMeta = {
  HighlightCategory.credential: (
    label: 'Yêu cầu mã xác thực / mật khẩu',
    defaultReason:
        'Yêu cầu cung cấp mã OTP, mật khẩu, mã PIN hoặc thông tin định danh có thể bị lợi dụng chiếm đoạt tài khoản.',
  ),
  HighlightCategory.financial: (
    label: 'Yêu cầu chuyển tiền / tài chính',
    defaultReason:
        'Nội dung đề cập đến chuyển khoản, nạp tiền hoặc tài khoản thụ hưởng cần được kiểm chứng độc lập.',
  ),
  HighlightCategory.impersonation: (
    label: 'Dấu hiệu giả mạo danh tính',
    defaultReason:
        'Nội dung xưng danh cơ quan chức năng, ngân hàng hoặc đơn vị uy tín để tạo lòng tin.',
  ),
  HighlightCategory.linkOrContact: (
    label: 'Liên kết / thông tin liên hệ',
    defaultReason:
        'Đường dẫn hoặc đầu mối liên hệ cần đối chiếu qua kênh chính thức trước khi tương tác.',
  ),
  HighlightCategory.urgency: (
    label: 'Tạo áp lực thời gian',
    defaultReason:
        'Cụm từ thúc ép hành động gấp nhằm khiến người nhận không kịp kiểm chứng.',
  ),
  HighlightCategory.manipulation: (
    label: 'Dấu hiệu dẫn dụ tâm lý',
    defaultReason:
        'Ngôn ngữ mang tính đe dọa, hứa hẹn hoặc thao túng cảm xúc cần cảnh giác.',
  ),
};

const Map<HighlightCategory, String> _infoHighlightCategoryLabels = {
  HighlightCategory.credential: 'Lưu ý bảo mật · Thông tin xác thực',
  HighlightCategory.financial: 'Lưu ý bảo mật · Giao dịch tài chính',
  HighlightCategory.impersonation: 'Lưu ý bảo mật · Tên tổ chức / đơn vị',
  HighlightCategory.linkOrContact: 'Lưu ý bảo mật · Liên kết / liên hệ',
  HighlightCategory.urgency: 'Lưu ý bảo mật · Mốc thời gian',
  HighlightCategory.manipulation: 'Lưu ý bảo mật',
};

({String title, String subtitle}) specialistRoleMeta(SpecialistRole role) =>
    _specialistRoleMeta[role]!;

String specialistStanceLabel(SpecialistStance stance) =>
    _specialistStanceLabels[stance]!;

({String label, String defaultReason}) highlightCategoryMeta(
  HighlightCategory category,
) => _highlightCategoryMeta[category]!;

bool isSafeRiskLevel(String? riskLevel) {
  final normalized = (riskLevel ?? '').trim().toUpperCase();
  return const {'LOW_RISK', 'SAFE', 'HAM', 'WHITELIST'}.contains(normalized);
}

bool isScamRiskLevel(String? riskLevel) {
  final normalized = (riskLevel ?? '').trim().toUpperCase();
  return const {'SCAM_RISK', 'DANGEROUS', 'SCAM', 'HIGH'}.contains(normalized);
}

final _councilMarkdownPattern = RegExp(
  r'\*\*Kết luận|Kết luận Đánh Giá Đa Chiều|Kết luận Hội đồng|Tỷ lệ đồng thuận|Chuyên gia AI|Early-Exit',
  caseSensitive: false,
);

final _placeholderBracketPattern = RegExp(r'\[[^\]]+\]');

bool looksLikeCouncilMarkdown(String? raw) {
  if (raw == null || raw.trim().isEmpty) return false;
  return _councilMarkdownPattern.hasMatch(raw);
}

bool isPlaceholderOrRedactedPhrase(String phrase) {
  final trimmed = phrase.trim();
  if (trimmed.length < 2) return true;
  if (trimmed.toUpperCase().contains('REDACTED')) return true;
  if (_placeholderBracketPattern.hasMatch(trimmed)) return true;
  return false;
}

String stripCouncilMarkdownTakeaway(String raw, {required String verdict}) {
  final cleaned = raw.replaceAll('**', '').trim();
  if (cleaned.isEmpty || looksLikeCouncilMarkdown(raw)) {
    final normalizedVerdict = verdict.trim().toUpperCase();
    if (isScamRiskLevel(normalizedVerdict)) {
      return 'Hệ thống chuyên gia AI phát hiện dấu hiệu rủi ro lừa đảo cao trong nội dung này.';
    }
    if (normalizedVerdict == 'SUSPICIOUS') {
      return 'Hệ thống chuyên gia AI phát hiện một số dấu hiệu đáng ngờ cần kiểm chứng độc lập.';
    }
    if (isSafeRiskLevel(normalizedVerdict)) {
      return 'Hệ thống chuyên gia AI đánh giá nội dung an toàn, chưa ghi nhận dấu hiệu lừa đảo.';
    }
    return 'Hệ thống chuyên gia AI chưa đủ cơ sở kết luận chắc chắn — hãy kiểm chứng qua kênh chính thức.';
  }
  return cleaned.replaceAll(RegExp(r'\s+'), ' ').trim();
}

@immutable
class SpecialistAssessment {
  const SpecialistAssessment({
    required this.id,
    required this.role,
    required this.title,
    required this.subtitle,
    required this.stance,
    required this.rationale,
    this.modelUsed,
    this.highlightLabel,
    this.highlightText,
  });

  final String id;
  final SpecialistRole role;
  final String title;
  final String subtitle;
  final SpecialistStance stance;
  final String rationale;
  final String? modelUsed;
  final String? highlightLabel;
  final String? highlightText;
}

@immutable
class SensitiveHighlight {
  const SensitiveHighlight({
    required this.phrase,
    required this.category,
    required this.severity,
    required this.reason,
    this.sourceRole,
  });

  final String phrase;
  final HighlightCategory category;
  final HighlightSeverity severity;
  final String reason;
  final String? sourceRole;

  String get phraseKey => phrase.trim().toLowerCase();

  String get effectiveLabel => severity == HighlightSeverity.info
      ? _infoHighlightCategoryLabels[category]!
      : highlightCategoryMeta(category).label;

  String get effectiveReason {
    final trimmed = reason.trim();
    return trimmed.isNotEmpty
        ? trimmed
        : highlightCategoryMeta(category).defaultReason;
  }
}

@immutable
class ParsedSynthesisSpecialist {
  const ParsedSynthesisSpecialist({
    required this.title,
    required this.content,
    this.model,
  });

  final String title;
  final String? model;
  final String content;
}

@immutable
class BrandIdentitySignal {
  const BrandIdentitySignal({
    this.senderHeader,
    required this.isRegisteredBrandname,
  });

  final String? senderHeader;
  final bool isRegisteredBrandname;
}

@immutable
class TokenAttribution {
  const TokenAttribution({required this.token, required this.weight});

  final String token;
  final double weight;
}

@immutable
class ParsedSynthesisBlock {
  const ParsedSynthesisBlock({
    this.verdictBadge,
    this.aiRiskScore,
    this.specialists = const [],
    this.plainLines = const [],
  });

  final String? verdictBadge;
  final String? aiRiskScore;
  final List<ParsedSynthesisSpecialist> specialists;
  final List<String> plainLines;
}

String? computeSpecialistConsensus(
  List<SpecialistAssessment> specialists,
  String? riskLevel,
) {
  if (specialists.isEmpty) return null;
  final target = _targetStanceForRiskLevel(riskLevel);
  if (target == null) return null;
  final matching = specialists.where((s) => s.stance == target).length;
  return '$matching/${specialists.length} chuyên gia đồng thuận';
}

SpecialistStance? _targetStanceForRiskLevel(String? riskLevel) {
  final normalized = (riskLevel ?? '').trim().toUpperCase();
  return switch (normalized) {
    'DANGEROUS' ||
    'HIGH_RISK' ||
    'SCAM_RISK' ||
    'SCAM' ||
    'HIGH' => SpecialistStance.scam,
    'SUSPICIOUS' || 'MEDIUM_RISK' || 'WARNING' => SpecialistStance.suspicious,
    'SAFE' ||
    'LOW_RISK' ||
    'HAM' ||
    'WHITELIST' ||
    'BENIGN' => SpecialistStance.benign,
    _ => null,
  };
}

@immutable
class Tier2AnalysisData {
  const Tier2AnalysisData({
    required this.tierExecuted,
    required this.leadModel,
    this.elapsedMs,
    this.scanId,
    this.consensusRatio,
    this.aiVerdict,
    this.finalSynthesis,
    this.specialists = const [],
    this.sensitiveHighlights = const [],
    this.detectedUrls = const [],
    this.isOfficialUrl = false,
    this.detectedPhones = const [],
    this.isOfficialHotline = false,
    this.urgencyKeywords = const [],
    this.brandIdentity,
    this.tokenAttributions = const [],
    this.executionProvenance,
  });

  final int tierExecuted;
  final String leadModel;
  final int? elapsedMs;
  final String? scanId;
  final String? consensusRatio;
  final String? aiVerdict;
  final String? finalSynthesis;
  final List<SpecialistAssessment> specialists;
  final List<SensitiveHighlight> sensitiveHighlights;
  final List<String> detectedUrls;
  final bool isOfficialUrl;
  final List<String> detectedPhones;
  final bool isOfficialHotline;
  final List<String> urgencyKeywords;
  final BrandIdentitySignal? brandIdentity;
  final List<TokenAttribution> tokenAttributions;
  final String? executionProvenance;

  bool get isTier2Council => specialists.isNotEmpty;

  bool get isSafeVerdict => isSafeRiskLevel(aiVerdict);

  Tier2AnalysisData copyWith({
    int? tierExecuted,
    String? leadModel,
    int? elapsedMs,
    String? scanId,
    String? consensusRatio,
    String? aiVerdict,
    String? finalSynthesis,
    List<SpecialistAssessment>? specialists,
    List<SensitiveHighlight>? sensitiveHighlights,
    List<String>? detectedUrls,
    bool? isOfficialUrl,
    List<String>? detectedPhones,
    bool? isOfficialHotline,
    List<String>? urgencyKeywords,
    BrandIdentitySignal? brandIdentity,
    List<TokenAttribution>? tokenAttributions,
    String? executionProvenance,
  }) {
    return Tier2AnalysisData(
      tierExecuted: tierExecuted ?? this.tierExecuted,
      leadModel: leadModel ?? this.leadModel,
      elapsedMs: elapsedMs ?? this.elapsedMs,
      scanId: scanId ?? this.scanId,
      consensusRatio: consensusRatio ?? this.consensusRatio,
      aiVerdict: aiVerdict ?? this.aiVerdict,
      finalSynthesis: finalSynthesis ?? this.finalSynthesis,
      specialists: specialists ?? this.specialists,
      sensitiveHighlights: sensitiveHighlights ?? this.sensitiveHighlights,
      detectedUrls: detectedUrls ?? this.detectedUrls,
      isOfficialUrl: isOfficialUrl ?? this.isOfficialUrl,
      detectedPhones: detectedPhones ?? this.detectedPhones,
      isOfficialHotline: isOfficialHotline ?? this.isOfficialHotline,
      urgencyKeywords: urgencyKeywords ?? this.urgencyKeywords,
      brandIdentity: brandIdentity ?? this.brandIdentity,
      tokenAttributions: tokenAttributions ?? this.tokenAttributions,
      executionProvenance: executionProvenance ?? this.executionProvenance,
    );
  }

  factory Tier2AnalysisData.fromAiDetailsMap(
    Map<String, dynamic> aiDetails, {
    int? elapsedMs,
    String? fallbackVerdict,
    String? fallbackSummary,
  }) {
    final verdictMap = _readMap(aiDetails['verdict']);
    final auditMap = _readMap(
      aiDetails['councilAudit'] ?? aiDetails['council_audit'],
    );
    final engineMap = _readMap(
      aiDetails['engineDetails'] ?? aiDetails['engine_details'],
    );
    final deliberation = _readMap(
      aiDetails['councilDeliberation'] ?? aiDetails['council_deliberation'],
    );
    final features = _readMap(
      aiDetails['deterministicFeatures'] ?? aiDetails['deterministic_features'],
    );

    final aiVerdict =
        _nonEmpty(verdictMap?['riskLevel'] ?? verdictMap?['risk_level']) ??
        _nonEmpty(fallbackVerdict);
    final isSafe = isSafeRiskLevel(aiVerdict);

    final rawSynthesis =
        _nonEmpty(
          deliberation?['final_synthesis'] ?? deliberation?['finalSynthesis'],
        ) ??
        (looksLikeCouncilMarkdown(fallbackSummary)
            ? fallbackSummary?.trim()
            : null);

    var specialists = _parseStructuredSpecialists(deliberation);
    if (specialists.isEmpty) {
      specialists = _parseAuditAgents(auditMap, fallbackVerdict: aiVerdict);
    }
    if (specialists.isEmpty && rawSynthesis != null) {
      specialists = parseSpecialistsFromSynthesis(
        rawSynthesis,
        fallbackVerdict: aiVerdict,
      );
    }
    if (specialists.isEmpty &&
        fallbackSummary != null &&
        fallbackSummary.trim().isNotEmpty) {
      specialists = parseSpecialistsFromSynthesis(
        fallbackSummary,
        fallbackVerdict: aiVerdict,
      );
    }

    final rawTier =
        (aiDetails['tierExecuted'] ?? aiDetails['tier_executed']) as num?;
    final tierExecuted = rawTier?.toInt() ?? (specialists.isNotEmpty ? 2 : 1);

    final leadModel =
        _nonEmpty(auditMap?['leadModel'] ?? auditMap?['lead_model']) ??
        _nonEmpty(engineMap?['modelName'] ?? engineMap?['model_name']) ??
        'ScamShield Core';

    final resolvedElapsed =
        elapsedMs ??
        ((aiDetails['executionTimeMs'] ?? aiDetails['execution_time_ms'])
                as num?)
            ?.round();

    final scanId = _nonEmpty(aiDetails['scanId'] ?? aiDetails['scan_id']);

    final computedConsensus = computeSpecialistConsensus(
      specialists,
      aiVerdict,
    );
    final fallbackRatio =
        _nonEmpty(
          deliberation?['consensus_ratio'] ?? deliberation?['consensusRatio'],
        ) ??
        _nonEmpty(auditMap?['consensusRatio'] ?? auditMap?['consensus_ratio']);
    final safeFallbackRatio =
        fallbackRatio != null && !fallbackRatio.contains('%')
        ? _normalizeConsensusText(fallbackRatio)
        : null;
    final consensusRatio = computedConsensus ?? safeFallbackRatio;

    final sensitiveHighlights = _parseSensitiveHighlights(
      deliberation?['sensitive_highlights'] ??
          deliberation?['sensitiveHighlights'],
      forceInfoSeverity: isSafe,
    );

    final urlAnalysis = _readMap(
      features?['url_analysis'] ?? features?['urlAnalysis'],
    );
    final phoneAnalysis = _readMap(
      features?['phone_analysis'] ?? features?['phoneAnalysis'],
    );
    final urgencyAnalysis = _readMap(
      features?['urgency_indicators'] ?? features?['urgencyIndicators'],
    );
    final brandIdentity = _parseBrandIdentity(
      features?['brand_identity'] ?? features?['brandIdentity'],
    );
    final tokenAttributions = _parseTokenAttributions(
      features?['visobert_token_attribution'] ??
          features?['visobertTokenAttribution'],
    );
    final executionProvenance = _nonEmpty(
      aiDetails['executionProvenance'] ?? aiDetails['execution_provenance'],
    );

    final detectedUrls = _readStringList(
      urlAnalysis?['detected_urls'] ?? urlAnalysis?['detectedUrls'],
    );
    final isOfficialUrl =
        (urlAnalysis?['is_in_official_whitelist'] ??
            urlAnalysis?['isInOfficialWhitelist']) ==
        true;

    final detectedPhones = _readStringList(
      phoneAnalysis?['detected_phones'] ?? phoneAnalysis?['detectedPhones'],
    );
    final isOfficialHotline =
        (phoneAnalysis?['is_official_hotline'] ??
            phoneAnalysis?['isOfficialHotline']) ==
        true;

    final urgencyKeywords = _readStringList(
      urgencyAnalysis?['matched_keywords'] ??
          urgencyAnalysis?['matchedKeywords'],
    );

    return Tier2AnalysisData(
      tierExecuted: tierExecuted,
      leadModel: leadModel,
      elapsedMs: resolvedElapsed,
      scanId: scanId,
      consensusRatio: consensusRatio,
      aiVerdict: aiVerdict,
      finalSynthesis: rawSynthesis,
      specialists: specialists,
      sensitiveHighlights: sensitiveHighlights,
      detectedUrls: detectedUrls,
      isOfficialUrl: isOfficialUrl,
      detectedPhones: detectedPhones,
      isOfficialHotline: isOfficialHotline,
      urgencyKeywords: urgencyKeywords,
      brandIdentity: brandIdentity,
      tokenAttributions: tokenAttributions,
      executionProvenance: executionProvenance,
    );
  }

  factory Tier2AnalysisData.fromLegacySummary({
    required String summary,
    required int tierExecuted,
    String? verdict,
    double? aiLatencyMs,
  }) {
    final trimmedSummary = summary.trim();
    final specialists = parseSpecialistsFromSynthesis(
      trimmedSummary,
      fallbackVerdict: verdict,
    );
    final consensus = computeSpecialistConsensus(specialists, verdict);
    final hasEarlyExit = RegExp(
      r'early[\s-]*exit',
      caseSensitive: false,
    ).hasMatch(trimmedSummary);
    final firstModel = specialists
        .map((s) => s.modelUsed)
        .whereType<String>()
        .where((m) => m.isNotEmpty)
        .firstOrNull;
    final leadModel = hasEarlyExit
        ? 'ForensicCouncil (Early-Exit)'
        : (firstModel ?? 'ScamShield AI');

    return Tier2AnalysisData(
      tierExecuted: tierExecuted > 0 ? tierExecuted : 2,
      leadModel: leadModel,
      elapsedMs: aiLatencyMs != null && aiLatencyMs > 0
          ? aiLatencyMs.round()
          : null,
      consensusRatio: consensus,
      aiVerdict: _nonEmpty(verdict),
      finalSynthesis: trimmedSummary.isNotEmpty ? trimmedSummary : null,
      specialists: specialists,
    );
  }
}

ParsedSynthesisBlock parseSynthesisBlock(String raw) {
  final sanitized = raw
      .replaceAll(
        RegExp(
          r'\*{0,2}Kết luận (?:Hội đồng|Đánh Giá Đa Chiều Từ AI|Đánh Giá Đa Chiều|tổng hợp):\s*\*{0,2}\s*',
          caseSensitive: false,
        ),
        '',
      )
      .replaceAll(RegExp(r'Hội đồng'), 'Hệ thống AI đa chiều')
      .replaceAll(RegExp(r'hội đồng'), 'hệ thống AI đa chiều')
      .trim();

  final bulletMatch = RegExp(r'(?:^|\n|\s)[-*•]\s*\*\*').firstMatch(sanitized);
  if (bulletMatch == null && !sanitized.contains('- **')) {
    final lines = sanitized
        .split(RegExp(r'\r?\n'))
        .map((line) => line.replaceAll('**', '').trim())
        .where((line) => line.isNotEmpty)
        .toList(growable: false);
    return ParsedSynthesisBlock(plainLines: lines);
  }

  final splitIdx = bulletMatch?.start ?? sanitized.indexOf('- **');
  final headerRaw = sanitized.substring(0, splitIdx).trim();
  final bodyRaw = sanitized.substring(splitIdx);

  final statusPart = headerRaw.split(
    RegExp(r'Điểm rủi ro tổng hợp|Tỷ lệ đồng thuận', caseSensitive: false),
  )[0];
  final verdictText = statusPart
      .replaceAll('**', '')
      .replaceAll(RegExp(r'\.\s*$'), '')
      .trim();

  final aiRiskScore = _extractAiRiskScoreFromText(headerRaw);

  final specRegex = RegExp(
    r'[-*•]\s*\*\*(.*?)\*\*\s*:\s*([\s\S]*?)(?=(?:[-*•]\s*\*\*|$))',
  );
  final specialists = <ParsedSynthesisSpecialist>[];
  for (final match in specRegex.allMatches(bodyRaw)) {
    final rawRole = (match.group(1) ?? '').replaceAll('**', '').trim();
    final content = (match.group(2) ?? '').replaceAll('**', '').trim();
    if (rawRole.isEmpty || content.isEmpty) continue;
    final (title, model) = _extractRoleTitleAndModel(rawRole);
    final role = _classifySpecialistRole(title);
    final normalizedTitle = role == SpecialistRole.other
        ? title
        : specialistRoleMeta(role).title;
    specialists.add(
      ParsedSynthesisSpecialist(
        title: normalizedTitle,
        model: model,
        content: content,
      ),
    );
  }

  return ParsedSynthesisBlock(
    verdictBadge: verdictText.isEmpty ? null : verdictText,
    aiRiskScore: aiRiskScore,
    specialists: specialists,
  );
}

List<SpecialistAssessment> parseSpecialistsFromSynthesis(
  String text, {
  String? fallbackVerdict,
}) {
  if (text.trim().isEmpty) return const [];
  final defaultStance = _stanceFromVerdict(fallbackVerdict);

  final results = <SpecialistAssessment>[];
  final boldRegex = RegExp(
    r'[-*•]\s*\*\*(.*?)\*\*\s*:\s*([\s\S]*?)(?=(?:\r?\n\s*[-*•]\s*\*\*|[-*•]\s*\*\*|$))',
  );
  final boldMatches = boldRegex.allMatches(text).toList(growable: false);

  if (boldMatches.isNotEmpty) {
    for (var i = 0; i < boldMatches.length; i++) {
      final match = boldMatches[i];
      final rawHeader = (match.group(1) ?? '').replaceAll('**', '').trim();
      final rationale = (match.group(2) ?? '')
          .replaceAll('**', '')
          .replaceAll(RegExp(r'\s+'), ' ')
          .trim();
      if (rawHeader.isEmpty || rationale.isEmpty) continue;
      final (cleanTitle, model) = _extractRoleTitleAndModel(rawHeader);
      final role = _classifySpecialistRole(cleanTitle);
      final meta = specialistRoleMeta(role);
      results.add(
        SpecialistAssessment(
          id: '${role.name}-$i',
          role: role,
          title: role == SpecialistRole.other ? cleanTitle : meta.title,
          subtitle: meta.subtitle,
          stance: defaultStance,
          rationale: rationale,
          modelUsed: model,
        ),
      );
    }
    return results;
  }

  final headingRegex = RegExp(
    r'^\s*(?:[•*-]\s*)?(?:\*\*)?Chuyên gia AI\s+([^:\r\n]+):\s*(?:\*\*)?[ \t]*',
    caseSensitive: false,
    multiLine: true,
  );
  final headings = headingRegex.allMatches(text).toList(growable: false);
  for (var i = 0; i < headings.length; i++) {
    final rawHeader = (headings[i].group(1) ?? '').replaceAll('**', '').trim();
    final rationale = text
        .substring(
          headings[i].end,
          i + 1 < headings.length ? headings[i + 1].start : text.length,
        )
        .replaceAll('**', '')
        .replaceAll(RegExp(r'\s+'), ' ')
        .trim();
    if (rawHeader.isEmpty || rationale.isEmpty) continue;
    final (cleanTitle, model) = _extractRoleTitleAndModel(rawHeader);
    final role = _classifySpecialistRole(cleanTitle);
    final meta = specialistRoleMeta(role);
    results.add(
      SpecialistAssessment(
        id: '${role.name}-$i',
        role: role,
        title: role == SpecialistRole.other ? cleanTitle : meta.title,
        subtitle: meta.subtitle,
        stance: defaultStance,
        rationale: rationale,
        modelUsed: model,
      ),
    );
  }
  return results;
}

List<SpecialistAssessment> _parseStructuredSpecialists(
  Map<String, dynamic>? deliberation,
) {
  if (deliberation == null) return const [];
  final list = <SpecialistAssessment>[];

  final finance = _readMap(
    deliberation['cyber_banking_specialist'] ??
        deliberation['cyberBankingSpecialist'],
  );
  if (finance != null) {
    final rationale = _cleanMarkdown(finance['rationale']);
    if (rationale.isNotEmpty) {
      final meta = specialistRoleMeta(SpecialistRole.finance);
      list.add(
        SpecialistAssessment(
          id: 'finance',
          role: SpecialistRole.finance,
          title: meta.title,
          subtitle: meta.subtitle,
          stance: _parseStance(finance['stance']),
          rationale: rationale,
          modelUsed: _nonEmpty(finance['model_used'] ?? finance['modelUsed']),
        ),
      );
    }
  }

  final psycho = _readMap(
    deliberation['psycho_teencode_specialist'] ??
        deliberation['psychoTeencodeSpecialist'],
  );
  if (psycho != null) {
    final rationale = _cleanMarkdown(psycho['rationale']);
    if (rationale.isNotEmpty) {
      final meta = specialistRoleMeta(SpecialistRole.psycho);
      final tactic = _cleanMarkdown(
        psycho['manipulation_tactic'] ?? psycho['manipulationTactic'],
      );
      list.add(
        SpecialistAssessment(
          id: 'psycho',
          role: SpecialistRole.psycho,
          title: meta.title,
          subtitle: meta.subtitle,
          stance: _parseStance(psycho['stance']),
          rationale: rationale,
          modelUsed: _nonEmpty(psycho['model_used'] ?? psycho['modelUsed']),
          highlightLabel: tactic.isNotEmpty ? 'Chiêu thức' : null,
          highlightText: tactic.isNotEmpty ? tactic : null,
        ),
      );
    }
  }

  final defender = _readMap(
    deliberation['public_defender'] ?? deliberation['publicDefender'],
  );
  if (defender != null) {
    final rationale = _cleanMarkdown(defender['rationale']);
    if (rationale.isNotEmpty) {
      final meta = specialistRoleMeta(SpecialistRole.defender);
      final exculpatory = _cleanMarkdown(
        defender['exculpatory_evidence'] ?? defender['exculpatoryEvidence'],
      );
      list.add(
        SpecialistAssessment(
          id: 'defender',
          role: SpecialistRole.defender,
          title: meta.title,
          subtitle: meta.subtitle,
          stance: _parseStance(defender['stance']),
          rationale: rationale,
          modelUsed: _nonEmpty(defender['model_used'] ?? defender['modelUsed']),
          highlightLabel: exculpatory.isNotEmpty ? 'Yếu tố giảm nhẹ' : null,
          highlightText: exculpatory.isNotEmpty ? exculpatory : null,
        ),
      );
    }
  }

  return list;
}

List<SpecialistAssessment> _parseAuditAgents(
  Map<String, dynamic>? auditMap, {
  String? fallbackVerdict,
}) {
  final rawAgents = auditMap?['agents'];
  if (rawAgents is! List<Object?>) return const [];
  final list = <SpecialistAssessment>[];
  for (var i = 0; i < rawAgents.length; i++) {
    final map = _readMap(rawAgents[i]);
    if (map == null) continue;
    final rationale = _cleanMarkdown(
      map['rationale'] ?? map['summary'] ?? map['reasoning'],
    );
    if (rationale.isEmpty) continue;
    final rawRole =
        _nonEmpty(map['role'] ?? map['name'] ?? map['agentName']) ?? '';
    final role = _classifySpecialistRole(rawRole);
    final meta = specialistRoleMeta(role);
    list.add(
      SpecialistAssessment(
        id: '${role.name}-audit-$i',
        role: role,
        title: role == SpecialistRole.other && rawRole.isNotEmpty
            ? rawRole
            : meta.title,
        subtitle: meta.subtitle,
        stance: map['stance'] != null
            ? _parseStance(map['stance'])
            : _stanceFromVerdict(fallbackVerdict),
        rationale: rationale,
        modelUsed: _nonEmpty(
          map['modelUsed'] ?? map['model_used'] ?? map['model'],
        ),
      ),
    );
  }
  return list;
}

List<SensitiveHighlight> _parseSensitiveHighlights(
  Object? raw, {
  required bool forceInfoSeverity,
}) {
  if (raw is! List<Object?>) return const [];
  final deduped = <String, SensitiveHighlight>{};
  for (final entry in raw) {
    final map = _readMap(entry);
    if (map == null) continue;
    final phrase = _nonEmpty(map['phrase']);
    if (phrase == null || isPlaceholderOrRedactedPhrase(phrase)) continue;
    final category = _parseHighlightCategory(map['category']);
    final severity = forceInfoSeverity
        ? HighlightSeverity.info
        : _parseHighlightSeverity(map['severity']);
    final reason = _cleanMarkdown(map['reason']);
    final item = SensitiveHighlight(
      phrase: phrase,
      category: category,
      severity: severity,
      reason: reason.isNotEmpty
          ? reason
          : highlightCategoryMeta(category).defaultReason,
      sourceRole: _nonEmpty(map['source_role'] ?? map['sourceRole']),
    );
    final key = item.phraseKey;
    final existing = deduped[key];
    if (existing == null ||
        _severityRank(item.severity) > _severityRank(existing.severity)) {
      deduped[key] = item;
    }
  }
  return deduped.values.toList(growable: false);
}

int _severityRank(HighlightSeverity severity) => switch (severity) {
  HighlightSeverity.danger => 3,
  HighlightSeverity.warning => 2,
  HighlightSeverity.info => 1,
};

HighlightCategory _parseHighlightCategory(Object? raw) {
  final normalized = (raw is String ? raw : '').trim().toLowerCase();
  return switch (normalized) {
    'credential' || 'otp' => HighlightCategory.credential,
    'financial' || 'banking' => HighlightCategory.financial,
    'impersonation' => HighlightCategory.impersonation,
    'link_or_contact' ||
    'linkorcontact' ||
    'url' ||
    'phone' => HighlightCategory.linkOrContact,
    'urgency' => HighlightCategory.urgency,
    _ => HighlightCategory.manipulation,
  };
}

HighlightSeverity _parseHighlightSeverity(Object? raw) {
  final normalized = (raw is String ? raw : '').trim().toLowerCase();
  return switch (normalized) {
    'danger' || 'high' || 'critical' => HighlightSeverity.danger,
    'info' || 'low' || 'safe' => HighlightSeverity.info,
    _ => HighlightSeverity.warning,
  };
}

SpecialistStance _parseStance(Object? raw) {
  final normalized = (raw is String ? raw : '').trim().toUpperCase();
  return switch (normalized) {
    'SCAM' || 'SCAM_RISK' || 'DANGEROUS' => SpecialistStance.scam,
    'SUSPICIOUS' || 'WARNING' || 'UNKNOWN' => SpecialistStance.suspicious,
    _ => SpecialistStance.benign,
  };
}

SpecialistStance _stanceFromVerdict(String? verdict) {
  if (isSafeRiskLevel(verdict)) return SpecialistStance.benign;
  if (isScamRiskLevel(verdict)) return SpecialistStance.scam;
  return SpecialistStance.suspicious;
}

SpecialistRole _classifySpecialistRole(String title) {
  final lower = title.toLowerCase();
  if (RegExp(
    r'cyber|financial|banking|pháp y|tài chính|dòng tiền',
    caseSensitive: false,
  ).hasMatch(lower)) {
    return SpecialistRole.finance;
  }
  if (RegExp(
    r'psycho|teencode|slang|tâm lý|thao túng|kịch bản',
    caseSensitive: false,
  ).hasMatch(lower)) {
    return SpecialistRole.psycho;
  }
  if (RegExp(
    r'defender|anti-false|biện hộ|phản biện|khách quan|chống cảnh báo giả|bảo vệ',
    caseSensitive: false,
  ).hasMatch(lower)) {
    return SpecialistRole.defender;
  }
  return SpecialistRole.other;
}

(String title, String? model) _extractRoleTitleAndModel(String rawRole) {
  final match = RegExp(r'^(.*?)\s*\(([^()]+)\)\s*$').firstMatch(rawRole);
  if (match != null) {
    final title = (match.group(1) ?? '').trim();
    final model = _nonEmpty(match.group(2));
    return (title.isNotEmpty ? title : rawRole, model);
  }
  return (rawRole, null);
}

String? _extractAiRiskScoreFromText(String text) {
  final compositeMatch = RegExp(
    r'Điểm rủi ro tổng hợp[^:.\r\n]*:\s*\**\s*(\d+(?:[.,]\d+)?)\s*(?:/\s*100)?',
    caseSensitive: false,
  ).firstMatch(text);
  if (compositeMatch != null) {
    final raw = compositeMatch.group(1)!.replaceAll(',', '.').trim();
    return '$raw/100';
  }
  final legacyMatch = RegExp(
    r'Tỷ lệ đồng thuận điều chỉnh[^:.\r\n]*:\s*\**\s*(\d+(?:[.,]\d+)?)\s*%',
    caseSensitive: false,
  ).firstMatch(text);
  if (legacyMatch != null) {
    final raw = legacyMatch.group(1)!.replaceAll(',', '.').trim();
    return '$raw/100';
  }
  return null;
}

BrandIdentitySignal? _parseBrandIdentity(Object? raw) {
  final map = _readMap(raw);
  if (map == null) return null;
  final rawSender = _nonEmpty(map['sender_header'] ?? map['senderHeader']);
  final senderHeader =
      rawSender != null &&
          rawSender.toLowerCase() != 'undefined' &&
          rawSender.toLowerCase() != 'null'
      ? rawSender
      : null;
  final isRegistered =
      (map['is_registered_brandname'] ?? map['isRegisteredBrandname']) == true;
  if (senderHeader == null &&
      map['is_registered_brandname'] == null &&
      map['isRegisteredBrandname'] == null) {
    return null;
  }
  return BrandIdentitySignal(
    senderHeader: senderHeader,
    isRegisteredBrandname: isRegistered,
  );
}

List<TokenAttribution> _parseTokenAttributions(Object? raw) {
  if (raw is! List<Object?>) return const [];
  final items = <TokenAttribution>[];
  for (final entry in raw) {
    final map = _readMap(entry);
    if (map == null) continue;
    final token = _nonEmpty(map['token']);
    final weight = map['weight'];
    if (token == null || weight is! num || !weight.isFinite) continue;
    items.add(TokenAttribution(token: token, weight: weight.toDouble()));
  }
  return items;
}

String _normalizeConsensusText(String raw) => raw
    .replaceAll(
      RegExp(r'Hội đồng|hội đồng', caseSensitive: false),
      'Chuyên gia AI',
    )
    .trim();

Map<String, dynamic>? _readMap(Object? raw) {
  if (raw is Map<String, dynamic>) return raw;
  if (raw is Map) {
    return raw.map((key, value) => MapEntry(key.toString(), value));
  }
  return null;
}

List<String> _readStringList(Object? raw) {
  if (raw is! List<Object?>) return const [];
  return raw
      .whereType<String>()
      .map((item) => item.trim())
      .where((item) => item.isNotEmpty)
      .toSet()
      .toList(growable: false);
}

String? _nonEmpty(Object? raw) {
  if (raw is! String) return null;
  final trimmed = raw.trim();
  return trimmed.isEmpty ? null : trimmed;
}

String _cleanMarkdown(Object? raw) {
  final text = _nonEmpty(raw);
  if (text == null) return '';
  return text.replaceAll('**', '').trim();
}
