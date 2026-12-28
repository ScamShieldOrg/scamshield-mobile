import 'dart:convert';

import 'package:flutter/foundation.dart';

import '../../data/models/auth_user.dart';
import '../shared/tier2_analysis_model.dart';

const kDefaultAnalyzedCallTtlDays = 10;
const kMinAnalyzedCallTtlDays = 1;
const kMaxAnalyzedCallTtlDays = 30;

int clampAnalyzedCallTtlDays(int days) =>
    days.clamp(kMinAnalyzedCallTtlDays, kMaxAnalyzedCallTtlDays);

String? resolveCallAccountKey(AuthUser? user) {
  if (user == null) return null;
  final id = user.id;
  if (id != null) {
    return 'user:$id';
  }
  final username = user.username.trim().toLowerCase();
  if (username.isEmpty) return null;
  return 'sub:$username';
}

enum CallAnalysisStatus { analyzing, completed, failed }

enum CallAnalysisErrorType { none, network, analysis }

enum CallDirection { incoming, outgoing }

enum CallVerdict { scamRisk, lowRisk, unknown, none }

enum CallFilterTab { all, scam, safe }

enum RecordingAnalysisState { unanalyzed, analyzing, completed, failed }

enum RecordingPickerFilter { all, unanalyzed, analyzed }

enum RecentCallType {
  incoming,
  outgoing,
  missed,
  rejected,
  blocked,
  other;

  static RecentCallType fromWire(Object? raw) {
    return switch (raw?.toString().trim().toUpperCase()) {
      'INCOMING' => RecentCallType.incoming,
      'OUTGOING' => RecentCallType.outgoing,
      'MISSED' => RecentCallType.missed,
      'REJECTED' => RecentCallType.rejected,
      'BLOCKED' => RecentCallType.blocked,
      _ => RecentCallType.other,
    };
  }

  String get label => switch (this) {
    RecentCallType.incoming => 'Cuộc gọi đến',
    RecentCallType.outgoing => 'Cuộc gọi đi',
    RecentCallType.missed => 'Cuộc gọi nhỡ',
    RecentCallType.rejected => 'Cuộc gọi từ chối',
    RecentCallType.blocked => 'Cuộc gọi bị chặn',
    RecentCallType.other => 'Cuộc gọi khác',
  };
}

@immutable
class RecentCallContactItem {
  const RecentCallContactItem({
    required this.canonicalNumber,
    required this.rawNumber,
    this.contactName = '',
    this.inContacts = false,
    this.latestTimestampMs = 0,
    this.callCount = 1,
    this.latestCallType = RecentCallType.other,
  });

  final String canonicalNumber;
  final String rawNumber;
  final String contactName;
  final bool inContacts;
  final int latestTimestampMs;
  final int callCount;
  final RecentCallType latestCallType;

  factory RecentCallContactItem.fromMap(Map<String, dynamic> map) {
    final rawNumber = ((map['rawNumber'] as String?) ?? '').trim();
    final canonicalRaw = ((map['canonicalNumber'] as String?) ?? '').trim();
    final canonical = canonicalRaw.isNotEmpty
        ? normalizeCanonicalCallNumber(canonicalRaw)
        : normalizeCanonicalCallNumber(rawNumber);
    final contactName = ((map['contactName'] as String?) ?? '').trim();
    final inContacts = map['inContacts'] == true || contactName.isNotEmpty;
    return RecentCallContactItem(
      canonicalNumber: canonical,
      rawNumber: rawNumber.isNotEmpty ? rawNumber : canonical,
      contactName: contactName,
      inContacts: inContacts,
      latestTimestampMs: (map['latestTimestampMs'] as num?)?.toInt() ?? 0,
      callCount: ((map['callCount'] as num?)?.toInt() ?? 1).clamp(1, 9999),
      latestCallType: RecentCallType.fromWire(map['latestCallType']),
    );
  }

  bool get hasContactName => contactName.trim().isNotEmpty;

  bool get isInContacts => inContacts || hasContactName;

  String get formattedPhoneNumber => formatManualPhoneInput(
    rawNumber.trim().isNotEmpty ? rawNumber : canonicalNumber,
  );

  String get displayTitle =>
      hasContactName ? contactName.trim() : formattedPhoneNumber;

  DateTime get latestCallAt =>
      DateTime.fromMillisecondsSinceEpoch(latestTimestampMs);

  bool matchesPhoneQuery(String query) {
    final trimmed = query.trim();
    if (trimmed.isEmpty) return true;
    final digitsQuery = trimmed.replaceAll(RegExp(r'[^0-9]'), '');
    if (digitsQuery.isEmpty) return true;
    final canonicalQuery = normalizeCanonicalCallNumber(trimmed);
    final rawDigits = rawNumber.replaceAll(RegExp(r'[^0-9]'), '');
    if (canonicalNumber.contains(digitsQuery) ||
        rawDigits.contains(digitsQuery)) {
      return true;
    }
    if (canonicalQuery.isNotEmpty && canonicalNumber.contains(canonicalQuery)) {
      return true;
    }
    return false;
  }
}

@immutable
class RecentCallListResult {
  const RecentCallListResult({
    required this.items,
    this.callLogPermissionGranted = true,
    this.contactsPermissionGranted = false,
  });

  final List<RecentCallContactItem> items;
  final bool callLogPermissionGranted;
  final bool contactsPermissionGranted;

  factory RecentCallListResult.fromMap(Map<String, dynamic> map) {
    final rawItems = map['items'] as List<Object?>? ?? const [];
    final items = rawItems
        .whereType<Map<Object?, Object?>>()
        .map(
          (entry) => RecentCallContactItem.fromMap(
            entry.map((k, v) => MapEntry(k.toString(), v)),
          ),
        )
        .where((item) => item.canonicalNumber.isNotEmpty)
        .toList(growable: false);

    return RecentCallListResult(
      items: items,
      callLogPermissionGranted: map['callLogPermissionGranted'] != false,
      contactsPermissionGranted: map['contactsPermissionGranted'] == true,
    );
  }
}

enum ManualPhoneValidationState { empty, invalid, valid }

@immutable
class ManualPhoneValidation {
  const ManualPhoneValidation({
    required this.state,
    required this.rawInput,
    this.cleanedInput = '',
    this.canonicalNumber = '',
    this.formattedNumber = '',
    this.errorMessage,
  });

  final ManualPhoneValidationState state;
  final String rawInput;
  final String cleanedInput;
  final String canonicalNumber;
  final String formattedNumber;
  final String? errorMessage;

  bool get isEmpty => state == ManualPhoneValidationState.empty;
  bool get isValid => state == ManualPhoneValidationState.valid;
  bool get isInvalid => state == ManualPhoneValidationState.invalid;
}

@immutable
class CallRecordingCandidate {
  const CallRecordingCandidate({
    required this.id,
    required this.audioUri,
    required this.displayName,
    this.sizeBytes = 0,
    this.lastModifiedMs = 0,
    this.relativePath = '',
    this.sourceMode = 'MEDIA_STORE',
    required this.callNumber,
    this.contactName = '',
    this.direction = CallDirection.incoming,
    this.callTimestampMs = 0,
    this.endedAtMs = 0,
    this.durationSec = 0,
    this.analysisState = RecordingAnalysisState.unanalyzed,
    this.existingRecordId = '',
    this.verdict = CallVerdict.none,
  });

  final String id;
  final String audioUri;
  final String displayName;
  final int sizeBytes;
  final int lastModifiedMs;
  final String relativePath;
  final String sourceMode;
  final String callNumber;
  final String contactName;
  final CallDirection direction;
  final int callTimestampMs;
  final int endedAtMs;
  final int durationSec;
  final RecordingAnalysisState analysisState;
  final String existingRecordId;
  final CallVerdict verdict;

  factory CallRecordingCandidate.fromMap(Map<String, dynamic> map) {
    final rawDirection = ((map['direction'] as String?) ?? 'INCOMING')
        .trim()
        .toUpperCase();
    final direction = rawDirection == 'OUTGOING'
        ? CallDirection.outgoing
        : CallDirection.incoming;
    final rawState = ((map['analysisState'] as String?) ?? 'UNANALYZED')
        .trim()
        .toUpperCase();
    final analysisState = switch (rawState) {
      'ANALYZING' => RecordingAnalysisState.analyzing,
      'COMPLETED' => RecordingAnalysisState.completed,
      'FAILED' => RecordingAnalysisState.failed,
      _ => RecordingAnalysisState.unanalyzed,
    };
    final rawVerdict = ((map['verdict'] as String?) ?? '').trim().toUpperCase();
    final verdict = switch (rawVerdict) {
      'SCAM_RISK' || 'SCAM' => CallVerdict.scamRisk,
      'LOW_RISK' || 'SAFE' || 'HAM' => CallVerdict.lowRisk,
      'UNKNOWN' => CallVerdict.unknown,
      _ => CallVerdict.none,
    };

    return CallRecordingCandidate(
      id: (map['id'] as String?) ?? '',
      audioUri: (map['audioUri'] as String?) ?? '',
      displayName: (map['displayName'] as String?) ?? '',
      sizeBytes: (map['sizeBytes'] as num?)?.toInt() ?? 0,
      lastModifiedMs: (map['lastModifiedMs'] as num?)?.toInt() ?? 0,
      relativePath: (map['relativePath'] as String?) ?? '',
      sourceMode: (map['sourceMode'] as String?) ?? '',
      callNumber: ((map['callNumber'] as String?) ?? '').trim(),
      contactName: ((map['contactName'] as String?) ?? '').trim(),
      direction: direction,
      callTimestampMs: (map['callTimestampMs'] as num?)?.toInt() ?? 0,
      endedAtMs: (map['endedAtMs'] as num?)?.toInt() ?? 0,
      durationSec: (map['durationSec'] as num?)?.toInt() ?? 0,
      analysisState: analysisState,
      existingRecordId: ((map['existingRecordId'] as String?) ?? '').trim(),
      verdict: verdict,
    );
  }

  Map<String, Object?> toAnalyzePayload() => {
    'audioUri': audioUri,
    'displayName': displayName,
    'sizeBytes': sizeBytes,
    'lastModifiedMs': lastModifiedMs,
    'relativePath': relativePath,
    'sourceMode': sourceMode,
    'callNumber': callNumber,
    'direction': direction == CallDirection.outgoing ? 'OUTGOING' : 'INCOMING',
    'answeredAtMs': callTimestampMs,
    'endedAtMs': endedAtMs,
    'durationSec': durationSec,
  };

  String get formattedPhoneNumber => formatVietnamesePhone(callNumber);

  bool get hasContactName => contactName.trim().isNotEmpty;

  String get displayTitle =>
      hasContactName ? contactName.trim() : formattedPhoneNumber;

  String get directionLabel =>
      direction == CallDirection.outgoing ? 'Cuộc gọi đi' : 'Cuộc gọi đến';

  DateTime get callTime => DateTime.fromMillisecondsSinceEpoch(
    callTimestampMs > 0 ? callTimestampMs : lastModifiedMs,
  );

  bool get isUnanalyzed => analysisState == RecordingAnalysisState.unanalyzed;

  bool get isAnalyzed => analysisState == RecordingAnalysisState.completed;

  bool get isScamRisk =>
      analysisState == RecordingAnalysisState.completed &&
      verdict == CallVerdict.scamRisk;

  bool get hasAudio => audioUri.isNotEmpty || displayName.isNotEmpty;
}

@immutable
class CallRecordingListResult {
  const CallRecordingListResult({
    required this.items,
    this.skippedWithoutPhoneCount = 0,
    this.callLogPermissionGranted = true,
  });

  final List<CallRecordingCandidate> items;
  final int skippedWithoutPhoneCount;
  final bool callLogPermissionGranted;

  factory CallRecordingListResult.fromMap(Map<String, dynamic> map) {
    final rawItems = map['items'] as List<Object?>? ?? const [];
    final items = rawItems
        .whereType<Map<Object?, Object?>>()
        .map(
          (entry) => CallRecordingCandidate.fromMap(
            entry.map((k, v) => MapEntry(k.toString(), v)),
          ),
        )
        .toList(growable: false);

    return CallRecordingListResult(
      items: items,
      skippedWithoutPhoneCount:
          (map['skippedWithoutPhoneCount'] as num?)?.toInt() ?? 0,
      callLogPermissionGranted: map['callLogPermissionGranted'] == true,
    );
  }
}

@immutable
class StartRecordingAnalysisResult {
  const StartRecordingAnalysisResult({
    required this.ok,
    this.alreadyExists = false,
    this.recordId = '',
    this.record,
    this.code = '',
    this.message = '',
  });

  final bool ok;
  final bool alreadyExists;
  final String recordId;
  final AnalyzedCallItem? record;
  final String code;
  final String message;

  factory StartRecordingAnalysisResult.fromMap(Map<String, dynamic> map) {
    final rawRecord = map['record'];
    final record = rawRecord is Map<Object?, Object?>
        ? AnalyzedCallItem.fromMap(
            rawRecord.map((k, v) => MapEntry(k.toString(), v)),
          )
        : null;
    return StartRecordingAnalysisResult(
      ok: map['ok'] == true,
      alreadyExists: map['alreadyExists'] == true,
      recordId: ((map['recordId'] as String?) ?? '').trim(),
      record: record,
      code: ((map['code'] as String?) ?? '').trim(),
      message: ((map['message'] as String?) ?? '').trim(),
    );
  }

  String get displayErrorMessage {
    final trimmed = message.trim();
    if (trimmed.isNotEmpty &&
        !_containsRawNetworkError(trimmed) &&
        !_containsRawTechnicalError(trimmed)) {
      return trimmed;
    }
    return switch (code) {
      'no_account' =>
        'Vui lòng đăng nhập tài khoản để bắt đầu phân tích bản ghi âm.',
      'invalid_phone' =>
        'Không xác định được số điện thoại hợp lệ cho bản ghi âm này.',
      'store_evicted' =>
        'Bộ nhớ lịch sử đã đầy bản ghi cũ hơn. Vui lòng tăng thời gian lưu hoặc xóa bớt lịch sử rồi thử lại.',
      _ => 'Không thể bắt đầu phân tích bản ghi âm này. Vui lòng thử lại.',
    };
  }
}

enum CallBlockState {
  unavailableNumber,
  unsupportedDevice,
  blockedActive,
  blockedPendingActivation,
  notBlockedReady,
  notBlockedNeedsRole,
}

@immutable
class DialogueTurn {
  const DialogueTurn({
    required this.speaker,
    required this.text,
    this.speakerIndex = 0,
  });

  final String? speaker;
  final String text;
  final int speakerIndex;
}

@immutable
class AnalyzedCallItem {
  const AnalyzedCallItem({
    required this.id,
    this.clientRecordingId = '',
    this.serverRecordingId = '',
    required this.callNumber,
    required this.direction,
    required this.answeredAtMs,
    required this.endedAtMs,
    required this.durationSec,
    required this.filename,
    required this.audioUri,
    required this.status,
    this.uploadProgress = 1.0,
    required this.verdict,
    required this.riskScore,
    required this.tierExecuted,
    required this.scamType,
    required this.summary,
    required this.transcript,
    required this.evidence,
    this.aiDetailsJson = '',
    required this.sttLatencyMs,
    required this.aiLatencyMs,
    required this.errorMessage,
    this.errorType = CallAnalysisErrorType.none,
    this.retryAttempt = 0,
    required this.updatedAtMs,
  });

  final String id;
  final String clientRecordingId;
  final String serverRecordingId;
  final String callNumber;
  final CallDirection direction;
  final int answeredAtMs;
  final int endedAtMs;
  final int durationSec;
  final String filename;
  final String audioUri;
  final CallAnalysisStatus status;
  final double uploadProgress;
  final CallVerdict verdict;
  final double riskScore;
  final int tierExecuted;
  final String scamType;
  final String summary;
  final String transcript;
  final List<String> evidence;
  final String aiDetailsJson;
  final double sttLatencyMs;
  final double aiLatencyMs;
  final String errorMessage;
  final CallAnalysisErrorType errorType;
  final int retryAttempt;
  final int updatedAtMs;

  factory AnalyzedCallItem.fromMap(Map<String, dynamic> map) {
    final rawStatus = (map['status'] as String? ?? 'COMPLETED').toUpperCase();
    final status = switch (rawStatus) {
      'ANALYZING' => CallAnalysisStatus.analyzing,
      'FAILED' => CallAnalysisStatus.failed,
      _ => CallAnalysisStatus.completed,
    };
    final rawDirection = (map['direction'] as String? ?? 'INCOMING')
        .toUpperCase();
    final direction = rawDirection == 'OUTGOING'
        ? CallDirection.outgoing
        : CallDirection.incoming;
    final rawVerdict = (map['verdict'] as String? ?? '').toUpperCase();
    final verdict = switch (rawVerdict) {
      'SCAM_RISK' || 'SCAM' => CallVerdict.scamRisk,
      'LOW_RISK' || 'SAFE' || 'HAM' => CallVerdict.lowRisk,
      'UNKNOWN' => CallVerdict.unknown,
      _ => CallVerdict.none,
    };
    final rawEvidence = map['evidence'] as List<Object?>? ?? const [];
    final evidence = rawEvidence
        .map((e) => e?.toString().trim() ?? '')
        .where((e) => e.isNotEmpty)
        .toList(growable: false);
    final rawErrorType = (map['errorType'] as String? ?? '')
        .trim()
        .toUpperCase();
    final errorType = switch (rawErrorType) {
      'NETWORK' => CallAnalysisErrorType.network,
      'ANALYSIS' => CallAnalysisErrorType.analysis,
      _ => CallAnalysisErrorType.none,
    };

    return AnalyzedCallItem(
      id: (map['id'] as String?) ?? '',
      clientRecordingId: (map['clientRecordingId'] as String?) ?? '',
      serverRecordingId: (map['serverRecordingId'] as String?) ?? '',
      callNumber: ((map['callNumber'] as String?) ?? '').trim().isEmpty
          ? 'Unknown'
          : (map['callNumber'] as String).trim(),
      direction: direction,
      answeredAtMs: (map['answeredAtMs'] as num?)?.toInt() ?? 0,
      endedAtMs: (map['endedAtMs'] as num?)?.toInt() ?? 0,
      durationSec: (map['durationSec'] as num?)?.toInt() ?? 0,
      filename: (map['filename'] as String?) ?? '',
      audioUri: (map['audioUri'] as String?) ?? '',
      status: status,
      uploadProgress: (map['uploadProgress'] as num?)?.toDouble() ?? 1.0,
      verdict: verdict,
      riskScore: (map['riskScore'] as num?)?.toDouble() ?? 0.0,
      tierExecuted: (map['tierExecuted'] as num?)?.toInt() ?? 0,
      scamType: (map['scamType'] as String?) ?? '',
      summary: (map['summary'] as String?) ?? '',
      transcript: (map['transcript'] as String?) ?? '',
      evidence: evidence,
      aiDetailsJson: (map['aiDetailsJson'] as String?) ?? '',
      sttLatencyMs: (map['sttLatencyMs'] as num?)?.toDouble() ?? 0.0,
      aiLatencyMs: (map['aiLatencyMs'] as num?)?.toDouble() ?? 0.0,
      errorMessage: (map['errorMessage'] as String?) ?? '',
      errorType: errorType,
      retryAttempt: (map['retryAttempt'] as num?)?.toInt() ?? 0,
      updatedAtMs: (map['updatedAtMs'] as num?)?.toInt() ?? 0,
    );
  }

  DateTime get answeredAt => DateTime.fromMillisecondsSinceEpoch(
    answeredAtMs > 0 ? answeredAtMs : updatedAtMs,
  );

  DateTime get endedAt => DateTime.fromMillisecondsSinceEpoch(
    endedAtMs > 0
        ? endedAtMs
        : (answeredAtMs > 0 ? answeredAtMs + durationSec * 1000 : updatedAtMs),
  );

  bool get isScamRisk =>
      status == CallAnalysisStatus.completed && verdict == CallVerdict.scamRisk;

  bool get isSafe =>
      status == CallAnalysisStatus.completed && verdict == CallVerdict.lowRisk;

  bool get isAnalyzing => status == CallAnalysisStatus.analyzing;

  bool get isRetrying => isAnalyzing && retryAttempt > 0;

  bool get isFailed => status == CallAnalysisStatus.failed;

  CallAnalysisErrorType get resolvedErrorType {
    if (errorType != CallAnalysisErrorType.none) return errorType;
    if (!isFailed) return CallAnalysisErrorType.none;
    return classifyCallAnalysisError(
      errorMessage,
      declaredType: errorType,
    ).type;
  }

  String get displayErrorMessage => isFailed
      ? classifyCallAnalysisError(errorMessage, declaredType: errorType).message
      : '';

  bool get hasAudio => audioUri.isNotEmpty || filename.isNotEmpty;

  String get normalizedDigits => callNumber.replaceAll(RegExp(r'[^0-9]'), '');

  String get formattedPhoneNumber => formatVietnamesePhone(callNumber);

  String get directionLabel =>
      direction == CallDirection.outgoing ? 'Cuộc gọi đi' : 'Cuộc gọi đến';

  String get verdictName => switch (verdict) {
    CallVerdict.scamRisk => 'SCAM_RISK',
    CallVerdict.lowRisk => 'LOW_RISK',
    CallVerdict.unknown => 'UNKNOWN',
    CallVerdict.none => '',
  };

  Tier2AnalysisData? get tier2Analysis {
    final rawJson = aiDetailsJson.trim();
    if (rawJson.isNotEmpty) {
      try {
        final decoded = jsonDecode(rawJson);
        if (decoded is Map) {
          return Tier2AnalysisData.fromAiDetailsMap(
            decoded.map((key, value) => MapEntry(key.toString(), value)),
            elapsedMs: aiLatencyMs > 0 ? aiLatencyMs.round() : null,
            fallbackVerdict: verdictName,
            fallbackSummary: summary,
          );
        }
      } catch (_) {}
    }
    if (tierExecuted >= 2 || looksLikeCouncilMarkdown(summary)) {
      return Tier2AnalysisData.fromLegacySummary(
        summary: summary,
        tierExecuted: tierExecuted > 0 ? tierExecuted : 2,
        verdict: verdictName,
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
    final isSafe = verdict == CallVerdict.lowRisk;
    final list = <SensitiveHighlight>[];
    final seen = <String>{};
    for (final raw in evidence) {
      final phrase = raw.trim();
      if (isPlaceholderOrRedactedPhrase(phrase)) continue;
      final key = phrase.toLowerCase();
      if (!seen.add(key)) continue;
      list.add(
        SensitiveHighlight(
          phrase: phrase,
          category: HighlightCategory.manipulation,
          severity: isSafe ? HighlightSeverity.info : HighlightSeverity.danger,
          reason: isSafe
              ? 'Cụm từ được hệ thống AI ghi nhận trong lời thoại để bạn tham khảo thêm.'
              : 'Cụm từ khớp với dấu hiệu rủi ro được hệ thống phân tích trích xuất từ cuộc gọi.',
        ),
      );
    }
    return list;
  }

  bool matchesFilter(CallFilterTab filter) {
    return switch (filter) {
      CallFilterTab.all => true,
      CallFilterTab.scam => isScamRisk,
      CallFilterTab.safe => isSafe,
    };
  }

  bool matchesSearch(String query) {
    final trimmed = query.trim().toLowerCase();
    if (trimmed.isEmpty) return true;
    final digitsQuery = trimmed.replaceAll(RegExp(r'[^0-9]'), '');
    if (digitsQuery.isNotEmpty && normalizedDigits.contains(digitsQuery)) {
      return true;
    }
    return formattedPhoneNumber.toLowerCase().contains(trimmed) ||
        callNumber.toLowerCase().contains(trimmed) ||
        transcript.toLowerCase().contains(trimmed) ||
        summary.toLowerCase().contains(trimmed) ||
        scamType.toLowerCase().contains(trimmed) ||
        evidence.any((e) => e.toLowerCase().contains(trimmed));
  }
}

@immutable
class AudioPlaybackState {
  const AudioPlaybackState({
    this.recordId = '',
    this.audioUri = '',
    this.isPlaying = false,
    this.isPaused = false,
    this.failed = false,
    this.positionMs = 0,
    this.durationMs = 0,
    this.speed = 1.0,
  });

  final String recordId;
  final String audioUri;
  final bool isPlaying;
  final bool isPaused;
  final bool failed;
  final int positionMs;
  final int durationMs;
  final double speed;

  factory AudioPlaybackState.fromMap(Map<String, dynamic> map) {
    return AudioPlaybackState(
      recordId: (map['recordId'] as String?) ?? '',
      audioUri: (map['audioUri'] as String?) ?? '',
      isPlaying: map['isPlaying'] == true,
      isPaused: map['isPaused'] == true,
      failed: map['failed'] == true,
      positionMs: (map['positionMs'] as num?)?.toInt() ?? 0,
      durationMs: (map['durationMs'] as num?)?.toInt() ?? 0,
      speed: (map['speed'] as num?)?.toDouble() ?? 1.0,
    );
  }

  bool isActiveFor(String id) => recordId.isNotEmpty && recordId == id;
}

@immutable
class PendingBlockedHistoryRequest {
  const PendingBlockedHistoryRequest({this.expandedNumber});

  final String? expandedNumber;

  static PendingBlockedHistoryRequest? fromWire(Object? raw) {
    if (raw is! Map<Object?, Object?>) return null;
    final rawNumber = (raw['number'] as String?)?.trim();
    return PendingBlockedHistoryRequest(
      expandedNumber: (rawNumber == null || rawNumber.isEmpty)
          ? null
          : rawNumber,
    );
  }
}

@immutable
class BlockedCallLogEntry {
  const BlockedCallLogEntry({
    this.id,
    required this.timestampMs,
    required this.rawNumber,
    required this.normalizedNumber,
    this.reason = '',
  });

  final int? id;
  final int timestampMs;
  final String rawNumber;
  final String normalizedNumber;
  final String reason;

  factory BlockedCallLogEntry.fromMap(Map<String, dynamic> map) {
    final parsedId = (map['id'] as num?)?.toInt();
    return BlockedCallLogEntry(
      id: parsedId != null && parsedId > 0 ? parsedId : null,
      timestampMs: (map['timestampMs'] as num?)?.toInt() ?? 0,
      rawNumber: ((map['rawNumber'] as String?) ?? '').trim(),
      normalizedNumber: ((map['normalizedNumber'] as String?) ?? '').trim(),
      reason: ((map['reason'] as String?) ?? '').trim(),
    );
  }
}

@immutable
class BlockedCallHistoryGroup {
  const BlockedCallHistoryGroup({
    required this.canonicalNumber,
    required this.rawNumber,
    required this.timestampsMs,
    required this.isCurrentlyBlacklisted,
    this.recordIds = const [],
  });

  final String canonicalNumber;
  final String rawNumber;
  final List<int> timestampsMs;
  final bool isCurrentlyBlacklisted;
  final List<int> recordIds;

  int get blockedCount => timestampsMs.length;

  int get latestBlockedAtMs => timestampsMs.isEmpty ? 0 : timestampsMs.first;

  DateTime get latestBlockedAt =>
      DateTime.fromMillisecondsSinceEpoch(latestBlockedAtMs);

  String get formattedPhoneNumber => formatVietnamesePhone(
    canonicalNumber.isNotEmpty ? canonicalNumber : rawNumber,
  );

  bool matchesSearch(String query) {
    final trimmed = query.trim().toLowerCase();
    if (trimmed.isEmpty) return true;
    final digitsQuery = trimmed.replaceAll(RegExp(r'[^0-9]'), '');
    final canonicalQuery = normalizeCanonicalCallNumber(trimmed);
    final rawDigits = rawNumber.replaceAll(RegExp(r'[^0-9]'), '');
    if (digitsQuery.isNotEmpty &&
        (canonicalNumber.contains(digitsQuery) ||
            rawDigits.contains(digitsQuery))) {
      return true;
    }
    if (canonicalQuery.isNotEmpty && canonicalNumber.contains(canonicalQuery)) {
      return true;
    }
    return formattedPhoneNumber.toLowerCase().contains(trimmed) ||
        rawNumber.toLowerCase().contains(trimmed) ||
        canonicalNumber.toLowerCase().contains(trimmed);
  }
}

List<BlockedCallHistoryGroup> groupBlockedCallLogs(
  List<BlockedCallLogEntry> logs, {
  required Iterable<String> blacklistedNumbers,
}) {
  final blacklistedSet = <String>{
    for (final number in blacklistedNumbers)
      if (normalizeCanonicalCallNumber(number).isNotEmpty)
        normalizeCanonicalCallNumber(number),
  };

  final timestampsByCanonical = <String, List<int>>{};
  final recordIdsByCanonical = <String, List<int>>{};
  final latestRawByCanonical =
      <String, ({int timestampMs, String rawNumber})>{};

  for (final entry in logs) {
    if (entry.timestampMs <= 0) continue;
    var canonical = entry.normalizedNumber.trim().isNotEmpty
        ? normalizeCanonicalCallNumber(entry.normalizedNumber)
        : '';
    if (canonical.isEmpty && entry.rawNumber.trim().isNotEmpty) {
      canonical = normalizeCanonicalCallNumber(entry.rawNumber);
    }
    if (canonical.isEmpty) continue;

    (timestampsByCanonical[canonical] ??= <int>[]).add(entry.timestampMs);
    final entryId = entry.id;
    if (entryId != null && entryId > 0) {
      (recordIdsByCanonical[canonical] ??= <int>[]).add(entryId);
    }
    final preferredRaw = entry.rawNumber.trim().isNotEmpty
        ? entry.rawNumber.trim()
        : canonical;
    final existing = latestRawByCanonical[canonical];
    if (existing == null || entry.timestampMs > existing.timestampMs) {
      latestRawByCanonical[canonical] = (
        timestampMs: entry.timestampMs,
        rawNumber: preferredRaw,
      );
    }
  }

  final groups = <BlockedCallHistoryGroup>[];
  for (final entry in timestampsByCanonical.entries) {
    final canonical = entry.key;
    final sortedTimestamps = List<int>.from(entry.value)
      ..sort((a, b) => b.compareTo(a));
    final recordIds = recordIdsByCanonical[canonical];
    groups.add(
      BlockedCallHistoryGroup(
        canonicalNumber: canonical,
        rawNumber: latestRawByCanonical[canonical]?.rawNumber ?? canonical,
        timestampsMs: List<int>.unmodifiable(sortedTimestamps),
        isCurrentlyBlacklisted: blacklistedSet.contains(canonical),
        recordIds: recordIds == null
            ? const []
            : List<int>.unmodifiable(recordIds),
      ),
    );
  }

  groups.sort((a, b) {
    final byTime = b.latestBlockedAtMs.compareTo(a.latestBlockedAtMs);
    if (byTime != 0) return byTime;
    return a.canonicalNumber.compareTo(b.canonicalNumber);
  });

  return List<BlockedCallHistoryGroup>.unmodifiable(groups);
}

@immutable
class CallAnalysisSnapshot {
  const CallAnalysisSnapshot({
    required this.autoSyncEnabled,
    required this.apiBaseUrl,
    required this.recordingTreeUri,
    required this.lastScanStatus,
    required this.phoneStateGranted,
    required this.callLogGranted,
    required this.audioGranted,
    required this.notificationGranted,
    this.callScreeningRoleAvailable = true,
    this.callScreeningRoleHeld = false,
    this.callRedirectionRoleAvailable = true,
    this.callRedirectionRoleHeld = false,
    this.callScreeningEnabled = true,
    this.contactsPermissionGranted = false,
    this.historyTtlDays = kDefaultAnalyzedCallTtlDays,
    this.autoBlockOnScam = false,
    this.callerIdEnabled = true,
    this.overlayPermissionGranted = false,
    required this.analyzedCalls,
    required this.playbackState,
    required this.blacklistedNumbers,
    this.blockedCallLogs = const [],
    this.contactNamesByCanonical = const {},
  });

  final bool autoSyncEnabled;
  final String apiBaseUrl;
  final String recordingTreeUri;
  final String lastScanStatus;
  final bool phoneStateGranted;
  final bool callLogGranted;
  final bool audioGranted;
  final bool notificationGranted;
  final bool callScreeningRoleAvailable;
  final bool callScreeningRoleHeld;
  final bool callRedirectionRoleAvailable;
  final bool callRedirectionRoleHeld;
  final bool callScreeningEnabled;
  final bool contactsPermissionGranted;
  final int historyTtlDays;
  final bool autoBlockOnScam;
  final bool callerIdEnabled;
  final bool overlayPermissionGranted;
  final List<AnalyzedCallItem> analyzedCalls;
  final AudioPlaybackState playbackState;
  final List<String> blacklistedNumbers;
  final List<BlockedCallLogEntry> blockedCallLogs;
  final Map<String, String> contactNamesByCanonical;

  CallAnalysisSnapshot copyWith({
    bool? autoSyncEnabled,
    String? apiBaseUrl,
    String? recordingTreeUri,
    String? lastScanStatus,
    bool? phoneStateGranted,
    bool? callLogGranted,
    bool? audioGranted,
    bool? notificationGranted,
    bool? callScreeningRoleAvailable,
    bool? callScreeningRoleHeld,
    bool? callRedirectionRoleAvailable,
    bool? callRedirectionRoleHeld,
    bool? callScreeningEnabled,
    bool? contactsPermissionGranted,
    int? historyTtlDays,
    bool? autoBlockOnScam,
    bool? callerIdEnabled,
    bool? overlayPermissionGranted,
    List<AnalyzedCallItem>? analyzedCalls,
    AudioPlaybackState? playbackState,
    List<String>? blacklistedNumbers,
    List<BlockedCallLogEntry>? blockedCallLogs,
    Map<String, String>? contactNamesByCanonical,
  }) {
    return CallAnalysisSnapshot(
      autoSyncEnabled: autoSyncEnabled ?? this.autoSyncEnabled,
      apiBaseUrl: apiBaseUrl ?? this.apiBaseUrl,
      recordingTreeUri: recordingTreeUri ?? this.recordingTreeUri,
      lastScanStatus: lastScanStatus ?? this.lastScanStatus,
      phoneStateGranted: phoneStateGranted ?? this.phoneStateGranted,
      callLogGranted: callLogGranted ?? this.callLogGranted,
      audioGranted: audioGranted ?? this.audioGranted,
      notificationGranted: notificationGranted ?? this.notificationGranted,
      callScreeningRoleAvailable:
          callScreeningRoleAvailable ?? this.callScreeningRoleAvailable,
      callScreeningRoleHeld:
          callScreeningRoleHeld ?? this.callScreeningRoleHeld,
      callRedirectionRoleAvailable:
          callRedirectionRoleAvailable ?? this.callRedirectionRoleAvailable,
      callRedirectionRoleHeld:
          callRedirectionRoleHeld ?? this.callRedirectionRoleHeld,
      callScreeningEnabled: callScreeningEnabled ?? this.callScreeningEnabled,
      contactsPermissionGranted:
          contactsPermissionGranted ?? this.contactsPermissionGranted,
      historyTtlDays: historyTtlDays ?? this.historyTtlDays,
      autoBlockOnScam: autoBlockOnScam ?? this.autoBlockOnScam,
      callerIdEnabled: callerIdEnabled ?? this.callerIdEnabled,
      overlayPermissionGranted:
          overlayPermissionGranted ?? this.overlayPermissionGranted,
      analyzedCalls: analyzedCalls ?? this.analyzedCalls,
      playbackState: playbackState ?? this.playbackState,
      blacklistedNumbers: blacklistedNumbers ?? this.blacklistedNumbers,
      blockedCallLogs: blockedCallLogs ?? this.blockedCallLogs,
      contactNamesByCanonical:
          contactNamesByCanonical ?? this.contactNamesByCanonical,
    );
  }

  bool get hasAllPermissions =>
      phoneStateGranted &&
      callLogGranted &&
      audioGranted &&
      notificationGranted;

  List<BlockedCallHistoryGroup> get blockedCallGroups => groupBlockedCallLogs(
    blockedCallLogs,
    blacklistedNumbers: blacklistedNumbers,
  );

  int get totalBlockedCallsCount =>
      blockedCallGroups.fold<int>(0, (sum, group) => sum + group.blockedCount);

  bool isNumberBlacklisted(String rawNumber) {
    final canonical = normalizeCanonicalCallNumber(rawNumber);
    if (canonical.isEmpty) return false;
    return blacklistedNumbers.any(
      (n) => normalizeCanonicalCallNumber(n) == canonical,
    );
  }

  String contactNameFor(String number) {
    final canonical = normalizeCanonicalCallNumber(number);
    if (canonical.isEmpty) return '';
    final direct = contactNamesByCanonical[canonical]?.trim();
    if (direct != null && direct.isNotEmpty) return direct;
    for (final entry in contactNamesByCanonical.entries) {
      if (normalizeCanonicalCallNumber(entry.key) == canonical) {
        final trimmed = entry.value.trim();
        if (trimmed.isNotEmpty) return trimmed;
      }
    }
    return '';
  }

  factory CallAnalysisSnapshot.fromMap(Map<String, dynamic> map) {
    final rawCalls = map['analyzedCalls'] as List<Object?>? ?? const [];
    final calls = rawCalls
        .whereType<Map<Object?, Object?>>()
        .map(
          (entry) => AnalyzedCallItem.fromMap(
            entry.map((k, v) => MapEntry(k.toString(), v)),
          ),
        )
        .toList(growable: false);

    final rawPlayback = map['playbackState'] as Map<Object?, Object?>?;
    final playback = rawPlayback != null
        ? AudioPlaybackState.fromMap(
            rawPlayback.map((k, v) => MapEntry(k.toString(), v)),
          )
        : const AudioPlaybackState();

    final rawBlacklist =
        map['blacklistedNumbers'] as List<Object?>? ?? const [];
    final blacklist = rawBlacklist
        .map((e) => e?.toString().trim() ?? '')
        .where((e) => e.isNotEmpty)
        .toList(growable: false);

    final rawBlockedLogs = map['blockedCallLogs'] as List<Object?>? ?? const [];
    final blockedLogs = rawBlockedLogs
        .whereType<Map<Object?, Object?>>()
        .map(
          (entry) => BlockedCallLogEntry.fromMap(
            entry.map((k, v) => MapEntry(k.toString(), v)),
          ),
        )
        .toList(growable: false);

    final rawContactNames =
        map['contactNamesByCanonical'] as Map<Object?, Object?>?;
    final contactNames = <String, String>{};
    if (rawContactNames != null) {
      for (final entry in rawContactNames.entries) {
        final canonical = normalizeCanonicalCallNumber(
          entry.key?.toString() ?? '',
        );
        final name = (entry.value?.toString() ?? '').trim();
        if (canonical.isNotEmpty && name.isNotEmpty) {
          contactNames[canonical] = name;
        }
      }
    }

    final rawHistoryTtl = (map['historyTtlDays'] as num?)?.toInt();
    final historyTtlDays = rawHistoryTtl == null
        ? kDefaultAnalyzedCallTtlDays
        : clampAnalyzedCallTtlDays(rawHistoryTtl);

    return CallAnalysisSnapshot(
      autoSyncEnabled: map['autoSyncEnabled'] != false,
      apiBaseUrl: (map['apiBaseUrl'] as String?) ?? 'http://127.0.0.1:8080',
      recordingTreeUri: (map['recordingTreeUri'] as String?) ?? '',
      lastScanStatus: (map['lastScanStatus'] as String?) ?? '',
      phoneStateGranted: map['phoneStatePermissionGranted'] == true,
      callLogGranted: map['callLogPermissionGranted'] == true,
      audioGranted: map['audioPermissionGranted'] == true,
      notificationGranted: map['notificationPermissionGranted'] == true,
      callScreeningRoleAvailable: map['callScreeningRoleAvailable'] != false,
      callScreeningRoleHeld: map['callScreeningRoleHeld'] == true,
      callRedirectionRoleAvailable:
          map['callRedirectionRoleAvailable'] != false,
      callRedirectionRoleHeld: map['callRedirectionRoleHeld'] == true,
      callScreeningEnabled: map['callScreeningEnabled'] != false,
      contactsPermissionGranted: map['contactsPermissionGranted'] == true,
      historyTtlDays: historyTtlDays,
      autoBlockOnScam: map['autoBlockOnScam'] == true,
      callerIdEnabled: map['callerIdEnabled'] != false,
      overlayPermissionGranted: map['overlayPermissionGranted'] == true,
      analyzedCalls: calls,
      playbackState: playback,
      blacklistedNumbers: blacklist,
      blockedCallLogs: blockedLogs,
      contactNamesByCanonical: Map<String, String>.unmodifiable(contactNames),
    );
  }
}

CallBlockState resolveCallBlockState({
  required String callNumber,
  required bool isBlacklisted,
  required bool callScreeningRoleAvailable,
  required bool callScreeningRoleHeld,
  required bool callScreeningEnabled,
}) {
  if (normalizeCanonicalCallNumber(callNumber).isEmpty) {
    return CallBlockState.unavailableNumber;
  }
  if (!callScreeningRoleAvailable) {
    return CallBlockState.unsupportedDevice;
  }
  if (isBlacklisted) {
    return (callScreeningRoleHeld && callScreeningEnabled)
        ? CallBlockState.blockedActive
        : CallBlockState.blockedPendingActivation;
  }
  return callScreeningRoleHeld
      ? CallBlockState.notBlockedReady
      : CallBlockState.notBlockedNeedsRole;
}

String normalizeCanonicalCallNumber(String raw) {
  var value = raw.trim();
  if (value.isEmpty) return '';
  final lower = value.toLowerCase();
  if (lower.startsWith('tel:') || lower.startsWith('sip:')) {
    value = value.substring(4);
  }
  for (final delimiter in const [';', '?', '@']) {
    final idx = value.indexOf(delimiter);
    if (idx >= 0) {
      value = value.substring(0, idx);
    }
  }
  final digits = value.replaceAll(RegExp(r'[^0-9]'), '');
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

String formatVietnamesePhone(String raw) {
  final trimmed = raw.trim();
  if (trimmed.isEmpty || trimmed.toLowerCase() == 'unknown') {
    return 'Số không xác định';
  }
  final digits = trimmed.replaceAll(RegExp(r'[^0-9+]'), '');
  if (digits.startsWith('+84') && digits.length == 12) {
    return '+84 ${digits.substring(3, 6)} ${digits.substring(6, 9)} ${digits.substring(9)}';
  }
  final onlyDigits = digits.replaceAll('+', '');
  if (onlyDigits.length == 10 && onlyDigits.startsWith('0')) {
    return '${onlyDigits.substring(0, 4)} ${onlyDigits.substring(4, 7)} ${onlyDigits.substring(7)}';
  }
  if (onlyDigits.length == 11 && onlyDigits.startsWith('0')) {
    return '${onlyDigits.substring(0, 4)} ${onlyDigits.substring(4, 7)} ${onlyDigits.substring(7)}';
  }
  return trimmed;
}

const kMaxManualPhoneDigits = 15;

({bool hasLeadingPlus, String digits}) extractManualPhoneComponents(
  String raw,
) {
  var hasLeadingPlus = false;
  var sawDigit = false;
  final buffer = StringBuffer();
  for (var i = 0; i < raw.length; i++) {
    final code = raw.codeUnitAt(i);
    if (code >= 0x30 && code <= 0x39) {
      sawDigit = true;
      buffer.writeCharCode(code);
    } else if (code == 0x2B && !sawDigit && !hasLeadingPlus) {
      hasLeadingPlus = true;
    }
  }
  return (hasLeadingPlus: hasLeadingPlus, digits: buffer.toString());
}

String _groupPhoneDigits(String digits, List<int> breaks) {
  if (digits.isEmpty) return '';
  final buffer = StringBuffer();
  for (var i = 0; i < digits.length; i++) {
    if (breaks.contains(i)) {
      buffer.write(' ');
    }
    buffer.write(digits[i]);
  }
  return buffer.toString();
}

String formatManualPhoneInput(String raw) {
  final extracted = extractManualPhoneComponents(raw);
  final cappedDigits = extracted.digits.length > kMaxManualPhoneDigits
      ? extracted.digits.substring(0, kMaxManualPhoneDigits)
      : extracted.digits;
  if (cappedDigits.isEmpty) {
    return extracted.hasLeadingPlus ? '+' : '';
  }
  if (extracted.hasLeadingPlus) {
    if (cappedDigits.startsWith('84')) {
      return '+${_groupPhoneDigits(cappedDigits, const [2, 5, 8])}';
    }
    return '+${_groupPhoneDigits(cappedDigits, const [3, 6, 9, 12])}';
  }
  if (cappedDigits.startsWith('1800') || cappedDigits.startsWith('1900')) {
    return _groupPhoneDigits(cappedDigits, const [4, 8]);
  }
  if (cappedDigits.startsWith('0084')) {
    return _groupPhoneDigits(cappedDigits, const [4, 7, 10]);
  }
  if (cappedDigits.startsWith('84') && cappedDigits.length > 2) {
    return _groupPhoneDigits(cappedDigits, const [2, 5, 8]);
  }
  if (cappedDigits.startsWith('0')) {
    return _groupPhoneDigits(cappedDigits, const [4, 7]);
  }
  return _groupPhoneDigits(cappedDigits, const [3, 6, 9, 12]);
}

final _vnPlus84Pattern = RegExp(r'^84[1-9]\d{8,9}$');
final _vn0084Pattern = RegExp(r'^0084[1-9]\d{8,9}$');
final _vnLocalPattern = RegExp(r'^0[1-9]\d{8,9}$');
final _vnHotlinePattern = RegExp(r'^1[89]00\d{4,7}$');
final _internationalDigitsPattern = RegExp(r'^[1-9]\d{6,14}$');

ManualPhoneValidation validateManualBlockPhoneNumber(String raw) {
  final trimmed = raw.trim();
  if (trimmed.isEmpty) {
    return ManualPhoneValidation(
      state: ManualPhoneValidationState.empty,
      rawInput: raw,
    );
  }

  final extracted = extractManualPhoneComponents(trimmed);
  final digits = extracted.digits;
  if (digits.isEmpty) {
    return ManualPhoneValidation(
      state: ManualPhoneValidationState.invalid,
      rawInput: raw,
      errorMessage: 'Nhập thêm chữ số để tạo số điện thoại hợp lệ.',
    );
  }
  if (digits.length > kMaxManualPhoneDigits) {
    return ManualPhoneValidation(
      state: ManualPhoneValidationState.invalid,
      rawInput: raw,
      errorMessage: 'Số điện thoại không được vượt quá 15 chữ số.',
    );
  }

  final bool valid;
  final bool tooShort;
  if (extracted.hasLeadingPlus) {
    if (digits.startsWith('84')) {
      valid = _vnPlus84Pattern.hasMatch(digits);
      tooShort = digits.length < 11;
    } else {
      valid = _internationalDigitsPattern.hasMatch(digits);
      tooShort = digits.length < 7;
    }
  } else if (digits.startsWith('0084')) {
    valid = _vn0084Pattern.hasMatch(digits);
    tooShort = digits.length < 13;
  } else if (digits.startsWith('84')) {
    valid = _vnPlus84Pattern.hasMatch(digits);
    tooShort = digits.length < 11;
  } else if (digits.startsWith('1800') || digits.startsWith('1900')) {
    valid = _vnHotlinePattern.hasMatch(digits);
    tooShort = digits.length < 8;
  } else if (digits.startsWith('0')) {
    valid = _vnLocalPattern.hasMatch(digits);
    tooShort = digits.length < 10;
  } else {
    valid = false;
    tooShort = digits.length < 7;
  }

  final cleaned = '${extracted.hasLeadingPlus ? '+' : ''}$digits';
  final formatted = formatManualPhoneInput(cleaned);
  final canonical = normalizeCanonicalCallNumber(cleaned);

  if (!valid || canonical.isEmpty) {
    return ManualPhoneValidation(
      state: ManualPhoneValidationState.invalid,
      rawInput: raw,
      cleanedInput: cleaned,
      canonicalNumber: canonical,
      formattedNumber: formatted,
      errorMessage: tooShort
          ? 'Số điện thoại chưa đủ chữ số hợp lệ.'
          : 'Số điện thoại chưa đúng định dạng (ví dụ: 0912 345 678, +84 912 345 678 hoặc 1900 1234).',
    );
  }

  return ManualPhoneValidation(
    state: ManualPhoneValidationState.valid,
    rawInput: raw,
    cleanedInput: cleaned,
    canonicalNumber: canonical,
    formattedNumber: formatted,
  );
}

String formatCallListTime(DateTime answeredAt, {DateTime? now}) {
  if (answeredAt.millisecondsSinceEpoch <= 0) return '';
  final ref = now ?? DateTime.now();
  final today = DateTime(ref.year, ref.month, ref.day);
  final target = DateTime(answeredAt.year, answeredAt.month, answeredAt.day);
  final diffDays = today.difference(target).inDays;
  String two(int n) => n.toString().padLeft(2, '0');
  if (diffDays == 0) {
    return '${two(answeredAt.hour)}:${two(answeredAt.minute)}';
  }
  if (diffDays == 1) {
    return 'Hôm qua';
  }
  if (answeredAt.year == ref.year) {
    return '${two(answeredAt.day)}/${two(answeredAt.month)}';
  }
  return '${two(answeredAt.day)}/${two(answeredAt.month)}/${answeredAt.year}';
}

String formatCallDetailTimestamp(DateTime answeredAt, {DateTime? now}) {
  if (answeredAt.millisecondsSinceEpoch <= 0) return '';
  final ref = now ?? DateTime.now();
  final today = DateTime(ref.year, ref.month, ref.day);
  final target = DateTime(answeredAt.year, answeredAt.month, answeredAt.day);
  final diffDays = today.difference(target).inDays;
  String two(int n) => n.toString().padLeft(2, '0');
  final hhmm = '${two(answeredAt.hour)}:${two(answeredAt.minute)}';
  if (diffDays == 0) return 'Hôm nay · $hhmm';
  if (diffDays == 1) return 'Hôm qua · $hhmm';
  return '${two(answeredAt.day)}/${two(answeredAt.month)}/${answeredAt.year} · $hhmm';
}

String formatBlockedAttemptTimestamp(DateTime at, {DateTime? now}) {
  if (at.millisecondsSinceEpoch <= 0) return '';
  final ref = now ?? DateTime.now();
  final today = DateTime(ref.year, ref.month, ref.day);
  final target = DateTime(at.year, at.month, at.day);
  final diffDays = today.difference(target).inDays;
  String two(int n) => n.toString().padLeft(2, '0');
  final hhmmss = '${two(at.hour)}:${two(at.minute)}:${two(at.second)}';
  if (diffDays == 0) return 'Hôm nay · $hhmmss';
  if (diffDays == 1) return 'Hôm qua · $hhmmss';
  return '${two(at.day)}/${two(at.month)}/${at.year} · $hhmmss';
}

String formatCallTimeRange(DateTime answeredAt, DateTime endedAt) {
  if (answeredAt.millisecondsSinceEpoch <= 0) return '';
  String two(int n) => n.toString().padLeft(2, '0');
  final start =
      '${two(answeredAt.hour)}:${two(answeredAt.minute)}:${two(answeredAt.second)}';
  final end =
      '${two(endedAt.hour)}:${two(endedAt.minute)}:${two(endedAt.second)}';
  return '$start - $end';
}

String formatCallDuration(int seconds) {
  if (seconds <= 0) return 'Dưới 1 giây';
  final hours = seconds ~/ 3600;
  final minutes = (seconds % 3600) ~/ 60;
  final secs = seconds % 60;
  if (hours > 0) {
    return minutes > 0 ? '$hours giờ $minutes phút' : '$hours giờ';
  }
  if (minutes > 0) {
    return secs > 0 ? '$minutes phút $secs giây' : '$minutes phút';
  }
  return '$secs giây';
}

String formatAudioClock(int milliseconds) {
  final totalSec = (milliseconds < 0 ? 0 : milliseconds) ~/ 1000;
  final minutes = totalSec ~/ 60;
  final secs = totalSec % 60;
  return '${minutes.toString().padLeft(2, '0')}:${secs.toString().padLeft(2, '0')}';
}

int normalizeAnalysisProgressPercent(double uploadProgress) {
  return (uploadProgress * 100).round().clamp(0, 100);
}

String formatAnalysisStageMessage(int percent, {bool isRetrying = false}) {
  if (percent >= 100) {
    return 'Hoàn tất phân tích cuộc gọi';
  }
  if (isRetrying) {
    if (percent >= 87) {
      return 'Đang thử lại phân tích dấu hiệu lừa đảo bằng AI...';
    }
    if (percent >= 52) {
      return 'Đang thử lại chuyển giọng nói thành lời thoại...';
    }
    return 'Kết nối bị gián đoạn, đang tự động thử lại...';
  }
  if (percent >= 87) {
    return 'Đang phân tích dấu hiệu lừa đảo bằng AI...';
  }
  if (percent >= 52) {
    return 'Đang chuyển giọng nói thành lời thoại...';
  }
  if (percent > 0) {
    return 'Đang tải bản ghi âm lên máy chủ...';
  }
  return 'Đang chuẩn bị phân tích bản ghi âm...';
}

const _callAnalysisNetworkFallbackMessage =
    'Lỗi đường truyền tới máy chủ phân tích sau khi đã tự động thử lại. Vui lòng kiểm tra kết nối mạng và thử lại.';
const _callAnalysisFailureFallbackMessage =
    'Không thể hoàn tất phân tích AI cho bản ghi âm này. Vui lòng thử lại sau.';

const _rawNetworkErrorMarkers = <String>[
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

const _rawTechnicalErrorMarkers = <String>[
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

const _vietnameseNetworkHints = <String>[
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

final _httpStatusCodePattern = RegExp(
  r'\bhttp\s+\d{3}\b',
  caseSensitive: false,
);
final _gatewayHttpStatusPattern = RegExp(
  r'\bhttp\s+(?:408|502|503|504)\b',
  caseSensitive: false,
);
final _ipv4Pattern = RegExp(r'\b(?:\d{1,3}\.){3}\d{1,3}\b');
final _hostDomainPattern = RegExp(
  r'(?:^|[\s"'
  "'"
  r'(/\\:@])[a-z0-9-]+(?:\.[a-z0-9-]+)*\.(?:railway\.app|ngrok(?:-free)?\.(?:app|dev|io)|com|vn|net|org|io|dev|app)\b',
  caseSensitive: false,
);
final _bareHostnamePattern = RegExp(
  r'^[a-z0-9-]+(?:\.[a-z0-9-]+)+\.(?:railway\.app|ngrok(?:-free)?\.(?:app|dev|io)|com|vn|net|org|io|dev|app)(?::\d+)?$',
  caseSensitive: false,
);
final _stackTracePattern = RegExp(
  r'(?:^|\n)\s*(?:at\s+[\w.$]+\(|#\d+\s+\S+|caused by:|java\.|kotlin\.|okhttp)',
  caseSensitive: false,
);

bool _containsRawNetworkError(String text) {
  final lower = text.toLowerCase();
  if (_gatewayHttpStatusPattern.hasMatch(lower)) return true;
  if (_bareHostnamePattern.hasMatch(text.trim())) return true;
  return _rawNetworkErrorMarkers.any(lower.contains);
}

bool _containsRawTechnicalError(String text) {
  final lower = text.toLowerCase();
  if (_httpStatusCodePattern.hasMatch(lower)) return true;
  if (_ipv4Pattern.hasMatch(text)) return true;
  if (_hostDomainPattern.hasMatch(text)) return true;
  if (_stackTracePattern.hasMatch(text)) return true;
  return _rawTechnicalErrorMarkers.any(lower.contains);
}

({CallAnalysisErrorType type, String message}) classifyCallAnalysisError(
  String rawMessage, {
  CallAnalysisErrorType declaredType = CallAnalysisErrorType.none,
}) {
  final trimmed = rawMessage.trim();
  if (trimmed.isEmpty) {
    final fallbackType = declaredType == CallAnalysisErrorType.network
        ? CallAnalysisErrorType.network
        : CallAnalysisErrorType.analysis;
    return (
      type: fallbackType,
      message: fallbackType == CallAnalysisErrorType.network
          ? _callAnalysisNetworkFallbackMessage
          : _callAnalysisFailureFallbackMessage,
    );
  }
  if (declaredType != CallAnalysisErrorType.none) {
    final fallback = declaredType == CallAnalysisErrorType.network
        ? _callAnalysisNetworkFallbackMessage
        : _callAnalysisFailureFallbackMessage;
    if (_containsRawNetworkError(trimmed) ||
        _containsRawTechnicalError(trimmed)) {
      return (type: declaredType, message: fallback);
    }
    return (type: declaredType, message: trimmed);
  }
  if (_containsRawNetworkError(trimmed)) {
    return (
      type: CallAnalysisErrorType.network,
      message: _callAnalysisNetworkFallbackMessage,
    );
  }
  if (_containsRawTechnicalError(trimmed)) {
    return (
      type: CallAnalysisErrorType.analysis,
      message: _callAnalysisFailureFallbackMessage,
    );
  }
  final lower = trimmed.toLowerCase();
  final isVietnameseNetwork = _vietnameseNetworkHints.any(lower.contains);
  return (
    type: isVietnameseNetwork
        ? CallAnalysisErrorType.network
        : CallAnalysisErrorType.analysis,
    message: trimmed,
  );
}

final _speakerLinePattern = RegExp(
  r'^\s*(?:Người\s+)?([AB]|Người gọi|Người nhận)\s*:\s*(.*)$',
  caseSensitive: false,
);

List<DialogueTurn> parseDialogueTurns(String transcript) {
  final trimmed = transcript.trim();
  if (trimmed.isEmpty) return const [];

  final turns = <DialogueTurn>[];
  for (final rawLine in trimmed.split(RegExp(r'\r?\n'))) {
    final line = rawLine.trim();
    if (line.isEmpty) continue;
    final match = _speakerLinePattern.firstMatch(line);
    if (match != null) {
      final rawSpeaker = match.group(1)!.trim();
      final speaker = rawSpeaker.length == 1
          ? rawSpeaker.toUpperCase()
          : rawSpeaker;
      final body = (match.group(2) ?? '').trim();
      if (body.isNotEmpty) {
        turns.add(
          DialogueTurn(
            speaker: speaker,
            speakerIndex:
                speaker == 'B' || speaker.toLowerCase() == 'người nhận' ? 1 : 0,
            text: body,
          ),
        );
      }
    } else if (turns.isNotEmpty && turns.last.speaker != null) {
      final previous = turns.removeLast();
      turns.add(
        DialogueTurn(
          speaker: previous.speaker,
          speakerIndex: previous.speakerIndex,
          text: '${previous.text} $line',
        ),
      );
    } else {
      turns.add(DialogueTurn(speaker: null, text: line));
    }
  }
  return turns;
}
