import 'dart:convert';

import 'package:flutter/foundation.dart';

import '../../data/models/auth_user.dart';
import '../shared/tier2_analysis_model.dart';

String? resolveSmsAccountKey(AuthUser? user) {
  if (user == null) return null;
  final id = user.id;
  if (id != null) {
    return 'user:$id';
  }
  final username = user.username.trim().toLowerCase();
  if (username.isEmpty) return null;
  return 'sub:$username';
}

enum SmsAnalysisStatus {
  analyzing,
  completed,
  failed;

  static SmsAnalysisStatus fromWire(Object? raw) {
    return switch ((raw?.toString() ?? '').trim().toUpperCase()) {
      'ANALYZING' || 'PENDING' || 'IN_PROGRESS' => SmsAnalysisStatus.analyzing,
      'FAILED' || 'ERROR' => SmsAnalysisStatus.failed,
      _ => SmsAnalysisStatus.completed,
    };
  }
}

enum SmsUiBadge { scamRisk, safe, unanalyzed, analyzing }

enum SmsNotificationInterval {
  all(0, 'Tất cả'),
  oneHour(60, '1 giờ'),
  fourHours(240, '4 giờ'),
  eightHours(480, '8 giờ'),
  oneDay(1440, '1 ngày');

  const SmsNotificationInterval(this.minutes, this.label);

  final int minutes;
  final String label;

  bool get isDigest => minutes > 0;

  static SmsNotificationInterval fromMinutes(Object? raw) {
    final value = raw is num
        ? raw.toInt()
        : int.tryParse(raw?.toString() ?? '');
    for (final entry in values) {
      if (entry.minutes == value) return entry;
    }
    return SmsNotificationInterval.all;
  }
}

enum SmsErrorType {
  none,
  network,
  analysis;

  static SmsErrorType fromWire(Object? raw) {
    return switch ((raw?.toString() ?? '').trim().toUpperCase()) {
      'NETWORK' => SmsErrorType.network,
      'ANALYSIS' => SmsErrorType.analysis,
      _ => SmsErrorType.none,
    };
  }
}

const _scamVerdicts = <String>{
  'SCAM_RISK',
  'HIGH',
  'SCAM',
  'SUSPICIOUS',
  'DANGEROUS',
};

const _safeVerdicts = <String>{
  'LOW_RISK',
  'SAFE',
  'LEGITIMATE',
  'HAM',
  'WHITELIST',
};

SmsUiBadge resolveSmsUiBadge({
  required SmsAnalysisStatus status,
  required String verdict,
}) {
  if (status == SmsAnalysisStatus.analyzing) {
    return SmsUiBadge.analyzing;
  }
  if (status == SmsAnalysisStatus.failed) {
    return SmsUiBadge.unanalyzed;
  }
  final normalized = verdict.trim().toUpperCase();
  if (_scamVerdicts.contains(normalized)) {
    return SmsUiBadge.scamRisk;
  }
  if (_safeVerdicts.contains(normalized)) {
    return SmsUiBadge.safe;
  }
  return SmsUiBadge.unanalyzed;
}

String smsUiBadgeLabel(SmsUiBadge badge) => switch (badge) {
  SmsUiBadge.scamRisk => 'Nguy cơ lừa đảo',
  SmsUiBadge.safe => 'An toàn',
  SmsUiBadge.unanalyzed => 'Chưa phân tích',
  SmsUiBadge.analyzing => 'Đang phân tích',
};

final _letterPattern = RegExp(r'\p{L}', unicode: true);
final _alphanumericPattern = RegExp(r'[\p{L}0-9]', unicode: true);
final _multiWhitespacePattern = RegExp(r'\s+');
final _allowedSenderCharsPattern = RegExp(
  r'^[\p{L}0-9\s+\-_.\(\)]+$',
  unicode: true,
);

const kMinManualSmsSenderAlnum = 2;
const kMaxManualSmsSenderLength = 40;

String normalizeSmsSender(String raw) {
  final cleaned = raw.trim().replaceAll(_multiWhitespacePattern, ' ');
  if (cleaned.isEmpty) return '';

  if (_letterPattern.hasMatch(cleaned)) {
    return cleaned.toUpperCase();
  }

  final digits = cleaned.replaceAll(RegExp(r'[^0-9]'), '');
  if (digits.isEmpty) return '';

  if (digits.startsWith('0084') && digits.length >= 12) {
    final suffix = digits.substring(4);
    final subscriber = suffix.startsWith('0') ? suffix.substring(1) : suffix;
    return '0$subscriber';
  }
  if (digits.startsWith('84') && digits.length >= 10) {
    final suffix = digits.substring(2);
    final subscriber = suffix.startsWith('0') ? suffix.substring(1) : suffix;
    return '0$subscriber';
  }
  return digits;
}

String formatSmsSenderDisplay(String raw) {
  final trimmed = raw.trim().replaceAll(_multiWhitespacePattern, ' ');
  if (trimmed.isEmpty) return 'Không xác định';
  if (_letterPattern.hasMatch(trimmed)) {
    return trimmed;
  }

  final compact = trimmed.replaceAll(RegExp(r'[^0-9+]'), '');
  if (compact.startsWith('+84') && compact.length == 12) {
    return '+84 ${compact.substring(3, 6)} ${compact.substring(6, 9)} ${compact.substring(9)}';
  }
  final digits = compact.replaceAll('+', '');
  if (digits.startsWith('0') && (digits.length == 10 || digits.length == 11)) {
    return '${digits.substring(0, 4)} ${digits.substring(4, 7)} ${digits.substring(7)}';
  }
  return trimmed;
}

enum ManualSmsSenderValidationState { empty, invalid, valid }

@immutable
class ManualSmsSenderValidation {
  const ManualSmsSenderValidation({
    required this.state,
    required this.rawInput,
    this.cleanedInput = '',
    this.canonicalSender = '',
    this.displaySender = '',
    this.errorMessage,
  });

  final ManualSmsSenderValidationState state;
  final String rawInput;
  final String cleanedInput;
  final String canonicalSender;
  final String displaySender;
  final String? errorMessage;

  bool get isEmpty => state == ManualSmsSenderValidationState.empty;
  bool get isValid => state == ManualSmsSenderValidationState.valid;
  bool get isInvalid => state == ManualSmsSenderValidationState.invalid;
}

ManualSmsSenderValidation validateManualSmsSender(String raw) {
  final cleaned = raw.trim().replaceAll(_multiWhitespacePattern, ' ');
  if (cleaned.isEmpty) {
    return ManualSmsSenderValidation(
      state: ManualSmsSenderValidationState.empty,
      rawInput: raw,
    );
  }
  if (cleaned.length > kMaxManualSmsSenderLength) {
    return ManualSmsSenderValidation(
      state: ManualSmsSenderValidationState.invalid,
      rawInput: raw,
      cleanedInput: cleaned,
      errorMessage:
          'Tên người gửi hoặc đầu số không được vượt quá $kMaxManualSmsSenderLength ký tự.',
    );
  }
  if (!_allowedSenderCharsPattern.hasMatch(cleaned)) {
    return ManualSmsSenderValidation(
      state: ManualSmsSenderValidationState.invalid,
      rawInput: raw,
      cleanedInput: cleaned,
      errorMessage:
          'Chỉ nhập chữ, số và các ký tự hợp lệ như +, -, _, dấu chấm.',
    );
  }

  final alnumCount = _alphanumericPattern.allMatches(cleaned).length;
  final canonical = normalizeSmsSender(cleaned);
  if (alnumCount < kMinManualSmsSenderAlnum ||
      canonical.length < kMinManualSmsSenderAlnum) {
    return ManualSmsSenderValidation(
      state: ManualSmsSenderValidationState.invalid,
      rawInput: raw,
      cleanedInput: cleaned,
      canonicalSender: canonical,
      errorMessage:
          'Nhập ít nhất $kMinManualSmsSenderAlnum ký tự chữ hoặc số (VD: 0987654321, 1899, MobiFone).',
    );
  }

  return ManualSmsSenderValidation(
    state: ManualSmsSenderValidationState.valid,
    rawInput: raw,
    cleanedInput: cleaned,
    canonicalSender: canonical,
    displaySender: formatSmsSenderDisplay(cleaned),
  );
}

@immutable
class WatchedSmsSenderSummary {
  final bool isWatched;
  const WatchedSmsSenderSummary({
    this.isWatched = true,
    this.source = 'SMS',
    required this.canonicalSender,
    required this.rawSender,
    this.contactName = '',
    this.addedAtMs = 0,
    this.messageCount = 0,
    this.scamCount = 0,
    this.latestMessageId = '',
    this.latestBodyPreview = '',
    this.latestReceivedAtMs = 0,
    this.latestStatus,
    this.latestVerdict = '',
    this.hasAnalyzing = false,
  });

  final String source;
  final String canonicalSender;
  final String rawSender;
  final String contactName;
  final int addedAtMs;
  final int messageCount;
  final int scamCount;
  final String latestMessageId;
  final String latestBodyPreview;
  final int latestReceivedAtMs;
  final SmsAnalysisStatus? latestStatus;
  final String latestVerdict;
  final bool hasAnalyzing;

  factory WatchedSmsSenderSummary.fromMap(Map<String, dynamic> map) {
    final source = ((map['source'] as String?) ?? 'SMS').trim().toUpperCase();
    final rawSender =
        ((map['rawSender'] as String?) ??
                (map['displaySender'] as String?) ??
                '')
            .trim();
    final canonicalRaw = ((map['canonicalSender'] as String?) ?? '').trim();
    final canonical = canonicalRaw.isNotEmpty
        ? normalizeSmsSender(canonicalRaw)
        : normalizeSmsSender(rawSender);
    final rawStatus = (map['latestStatus'] as String?)?.trim();
    final parsedStatus = (rawStatus != null && rawStatus.isNotEmpty)
        ? SmsAnalysisStatus.fromWire(rawStatus)
        : null;
    final messageCount =
        (map['messageCount'] as num?)?.toInt() ??
        (map['analyzedCount'] as num?)?.toInt() ??
        0;
    final latestBodyPreview =
        ((map['latestBodyPreview'] as String?) ??
                (map['latestBody'] as String?) ??
                '')
            .trim();
    final latestReceivedAtMs =
        (map['latestReceivedAtMs'] as num?)?.toInt() ??
        (map['latestTimestampMs'] as num?)?.toInt() ??
        0;

    return WatchedSmsSenderSummary(
      isWatched: map['isWatched'] as bool? ?? true,
      source: source.isNotEmpty ? source : 'SMS',
      canonicalSender: canonical,
      rawSender: rawSender.isNotEmpty ? rawSender : canonical,
      contactName: ((map['contactName'] as String?) ?? '').trim(),
      addedAtMs: (map['addedAtMs'] as num?)?.toInt() ?? 0,
      messageCount: messageCount < 0 ? 0 : messageCount,
      scamCount: ((map['scamCount'] as num?)?.toInt() ?? 0).clamp(0, 999999),
      latestMessageId: ((map['latestMessageId'] as String?) ?? '').trim(),
      latestBodyPreview: latestBodyPreview,
      latestReceivedAtMs: latestReceivedAtMs,
      latestStatus: parsedStatus,
      latestVerdict: ((map['latestVerdict'] as String?) ?? '').trim(),
      hasAnalyzing:
          map['hasAnalyzing'] == true ||
          parsedStatus == SmsAnalysisStatus.analyzing,
    );
  }

  bool get isZalo => source == 'ZALO';

  bool get hasContactName => contactName.trim().isNotEmpty;

  String get _cleanSenderForDisplay {
    final raw = rawSender.trim();
    if (raw.isNotEmpty) {
      if (isZalo && raw.toUpperCase().startsWith('ZALO:')) {
        final stripped = raw.substring(5).trim();
        return stripped.isNotEmpty ? stripped : 'Zalo';
      }
      return raw;
    }
    final canonical = canonicalSender.trim();
    if (isZalo && canonical.toUpperCase().startsWith('ZALO:')) {
      final stripped = canonical.substring(5).trim();
      return stripped.isNotEmpty ? stripped : 'Zalo';
    }
    return canonical;
  }

  String get formattedSender {
    final clean = _cleanSenderForDisplay;
    if (isZalo) {
      return clean.isNotEmpty ? clean : 'Zalo';
    }
    return formatSmsSenderDisplay(clean);
  }

  String get displaySender =>
      hasContactName ? contactName.trim() : formattedSender;

  String? get secondarySenderLabel {
    if (!hasContactName) return null;
    if (formattedSender.toLowerCase() == contactName.trim().toLowerCase()) {
      return null;
    }
    return formattedSender;
  }

  bool get hasMessages =>
      messageCount > 0 ||
      latestMessageId.isNotEmpty ||
      latestBodyPreview.isNotEmpty ||
      latestReceivedAtMs > 0;

  SmsUiBadge? get latestBadge {
    if (hasAnalyzing) {
      return SmsUiBadge.analyzing;
    }
    if (!hasMessages && latestStatus == null) {
      return null;
    }
    final status = latestStatus ?? SmsAnalysisStatus.completed;
    return resolveSmsUiBadge(status: status, verdict: latestVerdict);
  }

  DateTime? get latestReceivedAt => latestReceivedAtMs > 0
      ? DateTime.fromMillisecondsSinceEpoch(latestReceivedAtMs)
      : null;

  WatchedSmsSenderSummary copyWithUnwatched() {
    return WatchedSmsSenderSummary(
      isWatched: false,
      source: source,
      canonicalSender: canonicalSender,
      rawSender: rawSender,
      contactName: contactName,
      addedAtMs: addedAtMs,
      messageCount: messageCount,
      scamCount: scamCount,
      latestMessageId: latestMessageId,
      latestBodyPreview: latestBodyPreview,
      latestReceivedAtMs: latestReceivedAtMs,
      latestStatus: latestStatus,
      latestVerdict: latestVerdict,
      hasAnalyzing: hasAnalyzing,
    );
  }

  WatchedSmsSenderSummary copyWithClearedHistory() {
    return WatchedSmsSenderSummary(
      isWatched: isWatched,
      source: source,
      canonicalSender: canonicalSender,
      rawSender: rawSender,
      contactName: contactName,
      addedAtMs: addedAtMs,
    );
  }

  bool matchesSearch(String query) {
    final trimmed = query.trim().toLowerCase();
    if (trimmed.isEmpty) return true;
    if (isZalo && 'zalo'.contains(trimmed)) {
      return true;
    }
    final canonicalQuery = normalizeSmsSender(query);
    if (canonicalQuery.isNotEmpty &&
        canonicalSender.toLowerCase().contains(canonicalQuery.toLowerCase())) {
      return true;
    }
    return displaySender.toLowerCase().contains(trimmed) ||
        formattedSender.toLowerCase().contains(trimmed) ||
        rawSender.toLowerCase().contains(trimmed) ||
        canonicalSender.toLowerCase().contains(trimmed) ||
        latestBodyPreview.toLowerCase().contains(trimmed);
  }
}

final _technicalAuditCodePattern = RegExp(r'^[A-Z][A-Z0-9]*(?:_[A-Z0-9]+)+$');
final _technicalScanIdPattern = RegExp(
  r'^SC-[A-Z0-9-]+$',
  caseSensitive: false,
);
const _technicalStageTokens = <String>{
  'VISOBERT',
  'BLACKLIST',
  'WHITELIST',
  'UNKNOWN',
  'COUNCIL',
};

bool isInvalidSmsEvidencePhrase(String raw) {
  final trimmed = raw.trim();
  if (trimmed.isEmpty) return true;
  if (isPlaceholderOrRedactedPhrase(trimmed)) return true;
  if ((trimmed.startsWith('{') && trimmed.endsWith('}')) ||
      (trimmed.startsWith('[') && trimmed.endsWith(']'))) {
    return true;
  }
  if (trimmed.contains('sourceStage:') || trimmed.contains('"sourceStage"')) {
    return true;
  }
  if (_technicalScanIdPattern.hasMatch(trimmed)) return true;
  if (_technicalAuditCodePattern.hasMatch(trimmed)) return true;
  if (_technicalStageTokens.contains(trimmed)) return true;
  return false;
}

@immutable
class AnalyzedSmsItem {
  const AnalyzedSmsItem({
    required this.id,
    this.source = 'SMS',
    required this.canonicalSender,
    required this.rawSender,
    this.contactName = '',
    required this.body,
    required this.receivedAtMs,
    required this.status,
    this.verdict = '',
    this.riskScore = 0.0,
    this.tierExecuted = 0,
    this.scamType = '',
    this.summary = '',
    this.safetyGuidance = '',
    this.decidedByStage = '',
    this.evidence = const [],
    this.aiDetailsJson = '',
    this.aiLatencyMs = 0.0,
    this.errorMessage = '',
    this.errorType = SmsErrorType.none,
    this.retryAttempt = 0,
    this.updatedAtMs = 0,
  });

  final String id;
  final String source;
  final String canonicalSender;
  final String rawSender;
  final String contactName;
  final String body;
  final int receivedAtMs;
  final SmsAnalysisStatus status;
  final String verdict;
  final double riskScore;
  final int tierExecuted;
  final String scamType;
  final String summary;
  final String safetyGuidance;
  final String decidedByStage;
  final List<String> evidence;
  final String aiDetailsJson;
  final double aiLatencyMs;
  final String errorMessage;
  final SmsErrorType errorType;
  final int retryAttempt;
  final int updatedAtMs;

  factory AnalyzedSmsItem.fromMap(Map<String, dynamic> map) {
    final rawSender =
        ((map['rawSender'] as String?) ?? (map['sender'] as String?) ?? '')
            .trim();
    final canonicalRaw = ((map['canonicalSender'] as String?) ?? '').trim();
    final canonical = canonicalRaw.isNotEmpty
        ? normalizeSmsSender(canonicalRaw)
        : normalizeSmsSender(rawSender);
    final rawEvidence = map['evidence'] as List<Object?>?;
    final evidence = <String>[];
    if (rawEvidence != null) {
      for (final item in rawEvidence) {
        if (item is! String) continue;
        final cleaned = item.trim();
        if (!isInvalidSmsEvidencePhrase(cleaned)) {
          evidence.add(cleaned);
        }
      }
    }
    if (evidence.isEmpty) {
      final rawReasonsJson = ((map['reasonsJson'] as String?) ?? '').trim();
      if (rawReasonsJson.isNotEmpty) {
        try {
          final decoded = jsonDecode(rawReasonsJson);
          if (decoded is List) {
            for (final item in decoded) {
              if (item is! String) continue;
              final cleaned = item.trim();
              if (!isInvalidSmsEvidencePhrase(cleaned)) {
                evidence.add(cleaned);
              }
            }
          }
        } catch (_) {}
      }
    }
    final aiLatencyMs =
        (map['aiLatencyMs'] as num?)?.toDouble() ??
        (map['localLatencyMs'] as num?)?.toDouble() ??
        0.0;

    return AnalyzedSmsItem(
      id: ((map['id'] as String?) ?? '').trim(),
      source: ((map['source'] as String?) ?? 'SMS').trim().toUpperCase(),
      canonicalSender: canonical,
      rawSender: rawSender.isNotEmpty ? rawSender : canonical,
      contactName: ((map['contactName'] as String?) ?? '').trim(),
      body: (map['body'] as String?) ?? '',
      receivedAtMs: (map['receivedAtMs'] as num?)?.toInt() ?? 0,
      status: SmsAnalysisStatus.fromWire(map['status']),
      verdict: ((map['verdict'] as String?) ?? '').trim(),
      riskScore: (map['riskScore'] as num?)?.toDouble() ?? 0.0,
      tierExecuted: (map['tierExecuted'] as num?)?.toInt() ?? 0,
      scamType: ((map['scamType'] as String?) ?? '').trim(),
      summary: ((map['summary'] as String?) ?? '').trim(),
      safetyGuidance: ((map['safetyGuidance'] as String?) ?? '').trim(),
      decidedByStage: ((map['decidedByStage'] as String?) ?? '').trim(),
      evidence: List<String>.unmodifiable(evidence),
      aiDetailsJson: (map['aiDetailsJson'] as String?) ?? '',
      aiLatencyMs: aiLatencyMs,
      errorMessage: ((map['errorMessage'] as String?) ?? '').trim(),
      errorType: SmsErrorType.fromWire(map['errorType']),
      retryAttempt: (map['retryAttempt'] as num?)?.toInt() ?? 0,
      updatedAtMs: (map['updatedAtMs'] as num?)?.toInt() ?? 0,
    );
  }

  SmsUiBadge get uiBadge => resolveSmsUiBadge(status: status, verdict: verdict);

  bool get isZalo => source == 'ZALO';

  bool get isAnalyzing => status == SmsAnalysisStatus.analyzing;

  bool get isFailed => status == SmsAnalysisStatus.failed;

  bool get isScamRisk => uiBadge == SmsUiBadge.scamRisk;

  bool get isSafe => uiBadge == SmsUiBadge.safe;

  bool get isUnanalyzed => uiBadge == SmsUiBadge.unanalyzed;

  bool get canRetry => isUnanalyzed && body.trim().isNotEmpty;

  bool get hasContactName => contactName.trim().isNotEmpty;

  String get formattedSender => formatSmsSenderDisplay(
    rawSender.trim().isNotEmpty ? rawSender : canonicalSender,
  );

  String get displaySender =>
      hasContactName ? contactName.trim() : formattedSender;

  DateTime get receivedAt => DateTime.fromMillisecondsSinceEpoch(
    receivedAtMs > 0 ? receivedAtMs : updatedAtMs,
  );

  String get normalizedDigits => rawSender.replaceAll(RegExp(r'[^0-9]'), '');

  SmsErrorType get resolvedErrorType {
    if (errorType != SmsErrorType.none) return errorType;
    if (!isFailed) return SmsErrorType.none;
    return classifySmsAnalysisError(errorMessage, declaredType: errorType).type;
  }

  String get displayErrorMessage => isFailed
      ? classifySmsAnalysisError(errorMessage, declaredType: errorType).message
      : '';

  Tier2AnalysisData? get tier2Analysis {
    final rawJson = aiDetailsJson.trim();
    if (rawJson.isNotEmpty) {
      try {
        final decoded = jsonDecode(rawJson);
        if (decoded is Map) {
          return Tier2AnalysisData.fromAiDetailsMap(
            decoded.map((key, value) => MapEntry(key.toString(), value)),
            elapsedMs: aiLatencyMs > 0 ? aiLatencyMs.round() : null,
            fallbackVerdict: verdict,
            fallbackSummary: summary,
          );
        }
      } catch (_) {}
    }
    if (tierExecuted >= 2 || looksLikeCouncilMarkdown(summary)) {
      return Tier2AnalysisData.fromLegacySummary(
        summary: summary,
        tierExecuted: tierExecuted > 0 ? tierExecuted : 2,
        verdict: verdict,
        aiLatencyMs: aiLatencyMs > 0 ? aiLatencyMs : null,
      );
    }
    return null;
  }

  List<SensitiveHighlight> get resolvedHighlights {
    final structured = tier2Analysis?.sensitiveHighlights;
    if (structured != null && structured.isNotEmpty) {
      return structured;
    }
    if (evidence.isEmpty) return const [];
    final safe = isSafe;
    final list = <SensitiveHighlight>[];
    final seen = <String>{};
    for (final raw in evidence) {
      final phrase = raw.trim();
      if (isInvalidSmsEvidencePhrase(phrase)) continue;
      final key = phrase.toLowerCase();
      if (!seen.add(key)) continue;
      list.add(
        SensitiveHighlight(
          phrase: phrase,
          category: HighlightCategory.manipulation,
          severity: safe ? HighlightSeverity.info : HighlightSeverity.danger,
          reason: safe
              ? 'Cụm từ được hệ thống AI ghi nhận trong tin nhắn để bạn tham khảo thêm.'
              : 'Cụm từ khớp với dấu hiệu rủi ro được hệ thống phân tích trích xuất từ tin nhắn.',
        ),
      );
    }
    return list.isEmpty ? const [] : list;
  }
}

@immutable
class RecentSmsSenderItem {
  const RecentSmsSenderItem({
    required this.canonicalSender,
    required this.rawSender,
    this.contactName = '',
    this.latestTimestampMs = 0,
    this.messageCount = 1,
  });

  final String canonicalSender;
  final String rawSender;
  final String contactName;
  final int latestTimestampMs;
  final int messageCount;

  factory RecentSmsSenderItem.fromMap(Map<String, dynamic> map) {
    final rawSender =
        ((map['rawSender'] as String?) ?? (map['sender'] as String?) ?? '')
            .trim();
    final canonicalRaw = ((map['canonicalSender'] as String?) ?? '').trim();
    final canonical = canonicalRaw.isNotEmpty
        ? normalizeSmsSender(canonicalRaw)
        : normalizeSmsSender(rawSender);

    return RecentSmsSenderItem(
      canonicalSender: canonical,
      rawSender: rawSender.isNotEmpty ? rawSender : canonical,
      contactName: ((map['contactName'] as String?) ?? '').trim(),
      latestTimestampMs: (map['latestTimestampMs'] as num?)?.toInt() ?? 0,
      messageCount: ((map['messageCount'] as num?)?.toInt() ?? 1).clamp(
        1,
        999999,
      ),
    );
  }

  bool get hasContactName => contactName.trim().isNotEmpty;

  String get formattedSender => formatSmsSenderDisplay(
    rawSender.trim().isNotEmpty ? rawSender : canonicalSender,
  );

  String get displayTitle =>
      hasContactName ? contactName.trim() : formattedSender;

  DateTime? get latestAt => latestTimestampMs > 0
      ? DateTime.fromMillisecondsSinceEpoch(latestTimestampMs)
      : null;

  bool matchesQuery(String query) {
    final trimmed = query.trim().toLowerCase();
    if (trimmed.isEmpty) return true;
    final canonicalQuery = normalizeSmsSender(query).toLowerCase();
    if (canonicalQuery.isNotEmpty &&
        canonicalSender.toLowerCase().contains(canonicalQuery)) {
      return true;
    }
    return displayTitle.toLowerCase().contains(trimmed) ||
        formattedSender.toLowerCase().contains(trimmed) ||
        rawSender.toLowerCase().contains(trimmed) ||
        canonicalSender.toLowerCase().contains(trimmed);
  }
}

@immutable
class RecentSmsSenderListResult {
  const RecentSmsSenderListResult({
    required this.items,
    this.smsPermissionGranted = true,
    this.contactsPermissionGranted = false,
  });

  final List<RecentSmsSenderItem> items;
  final bool smsPermissionGranted;
  final bool contactsPermissionGranted;

  factory RecentSmsSenderListResult.fromMap(Map<String, dynamic> map) {
    final rawItems = map['items'] as List<Object?>? ?? const [];
    final items = rawItems
        .whereType<Map<Object?, Object?>>()
        .map(
          (entry) => RecentSmsSenderItem.fromMap(
            entry.map((k, v) => MapEntry(k.toString(), v)),
          ),
        )
        .where((item) => item.canonicalSender.isNotEmpty)
        .toList(growable: false);

    return RecentSmsSenderListResult(
      items: items,
      smsPermissionGranted: map['smsPermissionGranted'] != false,
      contactsPermissionGranted: map['contactsPermissionGranted'] == true,
    );
  }
}

@immutable
class SmsAnalysisSnapshot {
  const SmsAnalysisSnapshot({
    this.smsEnabled = true,
    this.zaloEnabled = false,
    this.zaloWhitelist = const [],
    this.apiBaseUrl = '',
    this.smsPermissionGranted = false,
    this.notificationPermissionGranted = false,
    this.notificationListenerEnabled = false,
    this.contactsPermissionGranted = false,
    this.watchedSenders = const [],
    this.autoUnwatchOnScam = false,
    this.notificationInterval = SmsNotificationInterval.all,
  });

  const SmsAnalysisSnapshot.empty()
    : smsEnabled = true,
      zaloEnabled = false,
      zaloWhitelist = const [],
      apiBaseUrl = '',
      smsPermissionGranted = false,
      notificationPermissionGranted = false,
      notificationListenerEnabled = false,
      contactsPermissionGranted = false,
      watchedSenders = const [],
      autoUnwatchOnScam = false,
      notificationInterval = SmsNotificationInterval.all;

  final bool smsEnabled;
  final bool zaloEnabled;
  final List<String> zaloWhitelist;
  final String apiBaseUrl;
  final bool smsPermissionGranted;
  final bool notificationPermissionGranted;
  final bool notificationListenerEnabled;
  final bool contactsPermissionGranted;
  final List<WatchedSmsSenderSummary> watchedSenders;
  final bool autoUnwatchOnScam;
  final SmsNotificationInterval notificationInterval;

  bool get hasRequiredSmsPermissions =>
      smsPermissionGranted && notificationPermissionGranted;

  bool get hasAnalyzingMessages => watchedSenders.any(
    (sender) =>
        sender.hasAnalyzing ||
        sender.latestStatus == SmsAnalysisStatus.analyzing,
  );

  bool isSenderWatched(String rawSender) {
    final canonical = normalizeSmsSender(rawSender);
    if (canonical.isEmpty) return false;
    return watchedSenders.any(
      (entry) =>
          entry.isWatched &&
          !entry.isZalo &&
          normalizeSmsSender(entry.canonicalSender) == canonical,
    );
  }

  factory SmsAnalysisSnapshot.fromMap(Map<String, dynamic> map) {
    final rawWatched = map['watchedSenders'] as List<Object?>? ?? const [];
    final watchedSenders = rawWatched
        .whereType<Map<Object?, Object?>>()
        .map(
          (entry) => WatchedSmsSenderSummary.fromMap(
            entry.map((k, v) => MapEntry(k.toString(), v)),
          ),
        )
        .where((item) => item.canonicalSender.isNotEmpty)
        .toList(growable: false);

    final rawWhitelist = map['zaloWhitelist'] as List<Object?>? ?? const [];
    final zaloWhitelist = rawWhitelist
        .map((e) => e?.toString().trim() ?? '')
        .where((e) => e.isNotEmpty)
        .toList(growable: false);

    return SmsAnalysisSnapshot(
      smsEnabled: map.containsKey('smsEnabled')
          ? map['smsEnabled'] != false
          : map['enabled'] != false,
      zaloEnabled: map['zaloEnabled'] == true,
      zaloWhitelist: zaloWhitelist,
      apiBaseUrl: ((map['apiBaseUrl'] as String?) ?? '').trim(),
      smsPermissionGranted: map['smsPermissionGranted'] == true,
      notificationPermissionGranted:
          map['notificationPermissionGranted'] == true,
      notificationListenerEnabled: map['notificationListenerEnabled'] == true,
      contactsPermissionGranted: map['contactsPermissionGranted'] == true,
      watchedSenders: watchedSenders,
      autoUnwatchOnScam: map['autoUnwatchOnScam'] == true,
      notificationInterval: SmsNotificationInterval.fromMinutes(
        map['notificationIntervalMinutes'],
      ),
    );
  }
}

String formatSmsListTime(DateTime at, {DateTime? now}) {
  if (at.millisecondsSinceEpoch <= 0) return '';
  final ref = now ?? DateTime.now();
  final today = DateTime(ref.year, ref.month, ref.day);
  final target = DateTime(at.year, at.month, at.day);
  final diffDays = today.difference(target).inDays;
  String two(int n) => n.toString().padLeft(2, '0');
  if (diffDays == 0) {
    return '${two(at.hour)}:${two(at.minute)}';
  }
  if (diffDays == 1) {
    return 'Hôm qua';
  }
  if (at.year == ref.year) {
    return '${two(at.day)}/${two(at.month)}';
  }
  return '${two(at.day)}/${two(at.month)}/${at.year}';
}

String formatSmsThreadHeaderTime(DateTime at, {DateTime? now}) {
  if (at.millisecondsSinceEpoch <= 0) return '';
  final ref = now ?? DateTime.now();
  final today = DateTime(ref.year, ref.month, ref.day);
  final target = DateTime(at.year, at.month, at.day);
  final diffDays = today.difference(target).inDays;
  String two(int n) => n.toString().padLeft(2, '0');
  final hhmm = '${two(at.hour)}:${two(at.minute)}';
  if (diffDays == 0) return '$hhmm, Hôm nay';
  if (diffDays == 1) return '$hhmm, Hôm qua';
  if (at.year == ref.year) {
    return '$hhmm, ${two(at.day)}/${two(at.month)}';
  }
  return '$hhmm, ${two(at.day)}/${two(at.month)}/${at.year}';
}

String formatSmsDetailTimestamp(DateTime at, {DateTime? now}) {
  if (at.millisecondsSinceEpoch <= 0) return '';
  final ref = now ?? DateTime.now();
  final today = DateTime(ref.year, ref.month, ref.day);
  final target = DateTime(at.year, at.month, at.day);
  final diffDays = today.difference(target).inDays;
  String two(int n) => n.toString().padLeft(2, '0');
  final hhmm = '${two(at.hour)}:${two(at.minute)}';
  if (diffDays == 0) return 'Hôm nay · $hhmm';
  if (diffDays == 1) return 'Hôm qua · $hhmm';
  return '${two(at.day)}/${two(at.month)}/${at.year} · $hhmm';
}

bool shouldShowThreadTimeHeader(DateTime? previous, DateTime current) {
  if (previous == null) return true;
  if (previous.year != current.year ||
      previous.month != current.month ||
      previous.day != current.day) {
    return true;
  }
  return current.difference(previous).abs().inMinutes >= 30;
}

const _smsNetworkFallbackMessage =
    'Lỗi đường truyền tới máy chủ phân tích. Vui lòng kiểm tra kết nối mạng và thử phân tích lại.';
const _smsFailureFallbackMessage =
    'Chưa thể hoàn tất phân tích AI cho tin nhắn này. Vui lòng thử phân tích lại sau.';

const _smsRawNetworkMarkers = <String>[
  'unable to resolve host',
  'no address associated with hostname',
  'hostname',
  'failed to connect',
  'failed host lookup',
  'unknownhostexception',
  'connectexception',
  'socketexception',
  'socket',
  'connection reset',
  'connection refused',
  'connection closed',
  'broken pipe',
  'eofexception',
  'timed out',
  'timeout',
  'ssl',
  'http 502',
  'http 503',
  'http 504',
  'http 408',
];

const _smsRawTechnicalMarkers = <String>[
  'http://',
  'https://',
  'exception',
  'json',
  'multipart',
  '.railway.app',
  '.ngrok',
  '127.0.0.1',
  '10.0.2.2',
];

const _smsVietnameseNetworkHints = <String>[
  'đường truyền',
  'kết nối mạng',
  'kết nối máy chủ',
  'kết nối tới máy chủ',
  'mất kết nối',
  'không kết nối được',
  'không thể kết nối',
  'phản hồi quá lâu',
  'quá thời gian',
];

final _smsHttpStatusPattern = RegExp(r'\bhttp\s+\d{3}\b', caseSensitive: false);
final _smsGatewayHttpPattern = RegExp(
  r'\bhttp\s+(?:408|502|503|504)\b',
  caseSensitive: false,
);
final _smsIpv4Pattern = RegExp(r'\b(?:\d{1,3}\.){3}\d{1,3}\b');
final _smsHostDomainPattern = RegExp(
  r'(?:^|[\s"'
  "'"
  r'(/\\:@])[a-z0-9-]+(?:\.[a-z0-9-]+)*\.(?:railway\.app|ngrok(?:-free)?\.(?:app|dev|io)|com|vn|net|org|io|dev|app)\b',
  caseSensitive: false,
);
final _smsStackTracePattern = RegExp(
  r'(?:^|\n)\s*(?:at\s+[\w.$]+\(|#\d+\s+\S+|caused by:|java\.|kotlin\.|okhttp)',
  caseSensitive: false,
);

bool _containsRawNetworkError(String text) {
  final lower = text.toLowerCase();
  if (_smsGatewayHttpPattern.hasMatch(lower)) return true;
  return _smsRawNetworkMarkers.any(lower.contains);
}

bool _containsRawTechnicalError(String text) {
  final lower = text.toLowerCase();
  if (_smsHttpStatusPattern.hasMatch(lower)) return true;
  if (_smsIpv4Pattern.hasMatch(text)) return true;
  if (_smsHostDomainPattern.hasMatch(text)) return true;
  if (_smsStackTracePattern.hasMatch(text)) return true;
  return _smsRawTechnicalMarkers.any(lower.contains);
}

({SmsErrorType type, String message}) classifySmsAnalysisError(
  String rawMessage, {
  SmsErrorType declaredType = SmsErrorType.none,
}) {
  final trimmed = rawMessage.trim();
  if (trimmed.isEmpty) {
    final fallbackType = declaredType == SmsErrorType.network
        ? SmsErrorType.network
        : SmsErrorType.analysis;
    return (
      type: fallbackType,
      message: fallbackType == SmsErrorType.network
          ? _smsNetworkFallbackMessage
          : _smsFailureFallbackMessage,
    );
  }
  if (declaredType != SmsErrorType.none) {
    final fallback = declaredType == SmsErrorType.network
        ? _smsNetworkFallbackMessage
        : _smsFailureFallbackMessage;
    if (_containsRawNetworkError(trimmed) ||
        _containsRawTechnicalError(trimmed)) {
      return (type: declaredType, message: fallback);
    }
    return (type: declaredType, message: trimmed);
  }
  if (_containsRawNetworkError(trimmed)) {
    return (type: SmsErrorType.network, message: _smsNetworkFallbackMessage);
  }
  if (_containsRawTechnicalError(trimmed)) {
    return (type: SmsErrorType.analysis, message: _smsFailureFallbackMessage);
  }
  final lower = trimmed.toLowerCase();
  final isVietnameseNetwork = _smsVietnameseNetworkHints.any(lower.contains);
  return (
    type: isVietnameseNetwork ? SmsErrorType.network : SmsErrorType.analysis,
    message: trimmed,
  );
}
