import 'package:flutter/foundation.dart';

enum CallAnalysisStatus { analyzing, completed, failed }

enum CallDirection { incoming, outgoing }

enum CallVerdict { scamRisk, lowRisk, unknown, none }

enum CallFilterTab { all, scam, analyzing }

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
    required this.sttLatencyMs,
    required this.aiLatencyMs,
    required this.errorMessage,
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
  final double sttLatencyMs;
  final double aiLatencyMs;
  final String errorMessage;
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
      sttLatencyMs: (map['sttLatencyMs'] as num?)?.toDouble() ?? 0.0,
      aiLatencyMs: (map['aiLatencyMs'] as num?)?.toDouble() ?? 0.0,
      errorMessage: (map['errorMessage'] as String?) ?? '',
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

  bool get isAnalyzing => status == CallAnalysisStatus.analyzing;

  bool get isFailed => status == CallAnalysisStatus.failed;

  bool get hasAudio => audioUri.isNotEmpty || filename.isNotEmpty;

  String get normalizedDigits => callNumber.replaceAll(RegExp(r'[^0-9]'), '');

  String get formattedPhoneNumber => formatVietnamesePhone(callNumber);

  String get directionLabel =>
      direction == CallDirection.outgoing ? 'Cuộc gọi đi' : 'Cuộc gọi đến';

  bool matchesFilter(CallFilterTab filter) {
    return switch (filter) {
      CallFilterTab.all => true,
      CallFilterTab.scam => isScamRisk,
      CallFilterTab.analyzing => isAnalyzing || isFailed,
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
    this.callScreeningRoleHeld = false,
    required this.analyzedCalls,
    required this.playbackState,
    required this.blacklistedNumbers,
  });

  final bool autoSyncEnabled;
  final String apiBaseUrl;
  final String recordingTreeUri;
  final String lastScanStatus;
  final bool phoneStateGranted;
  final bool callLogGranted;
  final bool audioGranted;
  final bool notificationGranted;
  final bool callScreeningRoleHeld;
  final List<AnalyzedCallItem> analyzedCalls;
  final AudioPlaybackState playbackState;
  final List<String> blacklistedNumbers;

  bool get hasAllPermissions =>
      phoneStateGranted &&
      callLogGranted &&
      audioGranted &&
      notificationGranted;

  bool isNumberBlacklisted(String rawNumber) {
    final canonical = normalizeCanonicalCallNumber(rawNumber);
    if (canonical.isEmpty) return false;
    return blacklistedNumbers.any(
      (n) => normalizeCanonicalCallNumber(n) == canonical,
    );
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

    return CallAnalysisSnapshot(
      autoSyncEnabled: map['autoSyncEnabled'] != false,
      apiBaseUrl: (map['apiBaseUrl'] as String?) ?? 'http://127.0.0.1:8080',
      recordingTreeUri: (map['recordingTreeUri'] as String?) ?? '',
      lastScanStatus: (map['lastScanStatus'] as String?) ?? '',
      phoneStateGranted: map['phoneStatePermissionGranted'] == true,
      callLogGranted: map['callLogPermissionGranted'] == true,
      audioGranted: map['audioPermissionGranted'] == true,
      notificationGranted: map['notificationPermissionGranted'] == true,
      callScreeningRoleHeld: map['callScreeningRoleHeld'] == true,
      analyzedCalls: calls,
      playbackState: playback,
      blacklistedNumbers: blacklist,
    );
  }
}

String normalizeCanonicalCallNumber(String raw) {
  final digits = raw.trim().replaceAll(RegExp(r'[^0-9]'), '');
  if (digits.isEmpty) return '';
  if (digits.startsWith('84') && digits.length >= 10) {
    return '0${digits.substring(2)}';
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

String formatAnalysisStageMessage(int percent) {
  if (percent >= 100) {
    return 'Hoàn tất phân tích cuộc gọi';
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

final _speakerLinePattern = RegExp(r'^\s*([^\d:\n][^:\n]{0,29}):\s*(.*)$');

int _resolveSpeakerIndex(String speaker, Map<String, int> speakerMap) {
  final key = speaker.trim().toLowerCase();
  final existing = speakerMap[key];
  if (existing != null) return existing;
  var index = speakerMap.length;
  if (key == 'người nhận' || key == 'b' || key == 'người b') {
    index = 1;
  } else if (key == 'người gọi' || key == 'a' || key == 'người a') {
    index = 0;
  }
  speakerMap[key] = index;
  return index;
}

List<DialogueTurn> parseDialogueTurns(String transcript) {
  final trimmed = transcript.trim();
  if (trimmed.isEmpty) return const [];

  final speakerMap = <String, int>{};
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
            speakerIndex: _resolveSpeakerIndex(speaker, speakerMap),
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
