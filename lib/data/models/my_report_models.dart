enum MyReportStatus {
  all('Tất cả', null),
  pending('Đang chờ duyệt', 'PENDING'),
  inReview('Đang kiểm duyệt', 'IN_REVIEW'),
  approved('Đã vào Blacklist', 'APPROVED'),
  withdrawn('Đã thu hồi', 'WITHDRAWN'),
  rejected('Bị từ chối', 'REJECTED');

  const MyReportStatus(this.filterLabel, this.apiValue);

  final String filterLabel;
  final String? apiValue;

  String get badgeLabel => switch (this) {
    MyReportStatus.all => 'Tất cả',
    MyReportStatus.pending => 'Đang chờ duyệt',
    MyReportStatus.inReview => 'Đang kiểm duyệt',
    MyReportStatus.approved => 'Đã kiểm duyệt',
    MyReportStatus.withdrawn => 'Đã thu hồi',
    MyReportStatus.rejected => 'Bị từ chối',
  };

  static MyReportStatus fromApi(String? raw) {
    final normalized = (raw ?? '').trim().toUpperCase();
    return switch (normalized) {
      'PENDING' => MyReportStatus.pending,
      'IN_REVIEW' => MyReportStatus.inReview,
      'APPROVED' || 'APPROVED_BLACKLIST' => MyReportStatus.approved,
      'WITHDRAWN' => MyReportStatus.withdrawn,
      'REJECTED' => MyReportStatus.rejected,
      _ => MyReportStatus.pending,
    };
  }
}

enum MyReportTargetType {
  phone,
  bank,
  website,
  telegram,
  apk;

  static MyReportTargetType fromApi(String? raw) {
    final normalized = (raw ?? '').trim().toUpperCase();
    if (normalized.contains('BANK')) return MyReportTargetType.bank;
    if (normalized.contains('WEB') ||
        normalized.contains('URL') ||
        normalized.contains('DOMAIN')) {
      return MyReportTargetType.website;
    }
    if (normalized.contains('TELEGRAM') || normalized.contains('SOCIAL')) {
      return MyReportTargetType.telegram;
    }
    if (normalized.contains('APK') ||
        normalized.contains('APP') ||
        normalized.contains('FILE')) {
      return MyReportTargetType.apk;
    }
    return MyReportTargetType.phone;
  }
}

class MyReportSummaryMetrics {
  const MyReportSummaryMetrics({
    required this.totalReports,
    required this.recentReports7Days,
    required this.blacklistedCount,
    required this.queriesProtected,
    required this.accuracyRate,
    required this.rankTitle,
    required this.reputationPoints,
    required this.currentTierProgress,
    required this.maxTierPoints,
  });

  static const empty = MyReportSummaryMetrics(
    totalReports: 0,
    recentReports7Days: 0,
    blacklistedCount: 0,
    queriesProtected: 0,
    accuracyRate: 0,
    rankTitle: 'Sentinel Tân Thủ',
    reputationPoints: 0,
    currentTierProgress: 0,
    maxTierPoints: 100,
  );

  final int totalReports;
  final int recentReports7Days;
  final int blacklistedCount;
  final int queriesProtected;
  final double accuracyRate;
  final String rankTitle;
  final int reputationPoints;
  final int currentTierProgress;
  final int maxTierPoints;

  factory MyReportSummaryMetrics.fromJson(Map<String, dynamic> json) {
    return MyReportSummaryMetrics(
      totalReports: _asInt(json['totalReports']),
      recentReports7Days: _asInt(json['recentReports7Days']),
      blacklistedCount: _asInt(json['blacklistedCount']),
      queriesProtected: _asInt(json['queriesProtected']),
      accuracyRate: _asDouble(json['accuracyRate']),
      rankTitle: _asNonEmptyString(json['rankTitle']) ?? 'Sentinel Tân Thủ',
      reputationPoints: _asInt(json['reputationPoints']),
      currentTierProgress: _asInt(json['currentTierProgress']),
      maxTierPoints: _asInt(json['maxTierPoints'], fallback: 100),
    );
  }
}

class MyReportStatusCounts {
  const MyReportStatusCounts({
    required this.all,
    required this.pending,
    required this.inReview,
    required this.approvedBlacklist,
    required this.withdrawn,
    required this.rejected,
  });

  static const empty = MyReportStatusCounts(
    all: 0,
    pending: 0,
    inReview: 0,
    approvedBlacklist: 0,
    withdrawn: 0,
    rejected: 0,
  );

  final int all;
  final int pending;
  final int inReview;
  final int approvedBlacklist;
  final int withdrawn;
  final int rejected;

  int countFor(MyReportStatus status) => switch (status) {
    MyReportStatus.all => all,
    MyReportStatus.pending => pending,
    MyReportStatus.inReview => inReview,
    MyReportStatus.approved => approvedBlacklist,
    MyReportStatus.withdrawn => withdrawn,
    MyReportStatus.rejected => rejected,
  };

  factory MyReportStatusCounts.fromJson(Map<String, dynamic> json) {
    return MyReportStatusCounts(
      all: _asInt(json['all']),
      pending: _asInt(json['pending']),
      inReview: _asInt(json['inReview']),
      approvedBlacklist: _asInt(json['approvedBlacklist']),
      withdrawn: _asInt(json['withdrawn']),
      rejected: _asInt(json['rejected']),
    );
  }
}

class MyReportCategory {
  const MyReportCategory({
    required this.id,
    required this.code,
    required this.name,
    this.description,
  });

  final int id;
  final String code;
  final String name;
  final String? description;

  factory MyReportCategory.fromJson(Map<String, dynamic> json) {
    return MyReportCategory(
      id: _asInt(json['id']),
      code: (json['code'] ?? '').toString(),
      name: (json['name'] ?? '').toString(),
      description: _asNonEmptyString(json['description']),
    );
  }
}

class MyReportRegion {
  const MyReportRegion({required this.code, required this.name});

  final String code;
  final String name;

  factory MyReportRegion.fromJson(Map<String, dynamic> json) {
    return MyReportRegion(
      code: (json['code'] ?? '').toString(),
      name: (json['name'] ?? '').toString(),
    );
  }
}

class MyReportItem {
  const MyReportItem({
    required this.id,
    required this.rawId,
    required this.hashId,
    required this.targetType,
    required this.targetValue,
    required this.targetSub,
    required this.category,
    this.categoryId,
    required this.submittedDate,
    required this.slaTime,
    required this.slaStatus,
    required this.evidenceBadge,
    required this.evidenceCount,
    required this.status,
  });

  final String id;
  final int rawId;
  final String hashId;
  final MyReportTargetType targetType;
  final String targetValue;
  final String targetSub;
  final String category;
  final int? categoryId;
  final String submittedDate;
  final String slaTime;
  final String slaStatus;
  final String evidenceBadge;
  final int evidenceCount;
  final MyReportStatus status;

  bool get isEditable => status == MyReportStatus.pending;

  factory MyReportItem.fromJson(Map<String, dynamic> json) {
    final rawId = _asInt(json['rawId']);
    final fallbackId = rawId > 0 ? '#RPT-$rawId' : '#RPT-0000';
    final evidenceCount = _asInt(json['evidenceCount']);
    return MyReportItem(
      id: _asNonEmptyString(json['id']) ?? fallbackId,
      rawId: rawId,
      hashId: _asNonEmptyString(json['hashId']) ?? '---',
      targetType: MyReportTargetType.fromApi(json['targetType']?.toString()),
      targetValue: _asNonEmptyString(json['targetValue']) ?? 'Không xác định',
      targetSub: _asNonEmptyString(json['targetSub']) ?? '',
      category: _asNonEmptyString(json['category']) ?? 'Chưa phân loại',
      categoryId: json['categoryId'] is num
          ? (json['categoryId'] as num).toInt()
          : null,
      submittedDate: _asNonEmptyString(json['submittedDate']) ?? 'Vừa xong',
      slaTime: _asNonEmptyString(json['slaTime']) ?? 'Đang xử lý',
      slaStatus: _asNonEmptyString(json['slaStatus']) ?? 'processing',
      evidenceBadge:
          _asNonEmptyString(json['evidenceBadge']) ??
          (evidenceCount > 0 ? '$evidenceCount tệp' : 'Chưa có bằng chứng'),
      evidenceCount: evidenceCount,
      status: MyReportStatus.fromApi(json['status']?.toString()),
    );
  }
}

class MyReportsPage {
  const MyReportsPage({
    required this.items,
    required this.currentPage,
    required this.totalItems,
    required this.totalPages,
    required this.hasNext,
    required this.hasPrevious,
  });

  final List<MyReportItem> items;
  final int currentPage;
  final int totalItems;
  final int totalPages;
  final bool hasNext;
  final bool hasPrevious;

  factory MyReportsPage.fromJson(Map<String, dynamic> json) {
    final rawList = json['data'] is List
        ? json['data'] as List<dynamic>
        : const <dynamic>[];
    final items = rawList
        .whereType<Map<String, dynamic>>()
        .map(MyReportItem.fromJson)
        .toList();
    return MyReportsPage(
      items: items,
      currentPage: _asInt(json['currentPage']),
      totalItems: _asInt(json['totalItems'], fallback: items.length),
      totalPages: _asInt(json['totalPages'], fallback: 1),
      hasNext: json['hasNext'] == true,
      hasPrevious: json['hasPrevious'] == true,
    );
  }
}

class MyReportEvidence {
  const MyReportEvidence({
    this.id,
    required this.evidenceType,
    this.fileUrl,
    this.readUrl,
    this.originalReadUrl,
    this.publishedReadUrl,
    this.canRestoreOriginal = false,
    this.fileName,
    this.fileHash,
    this.ocrText,
  }) : _restoreOriginal = false;

  final int? id;
  final String evidenceType;
  final String? fileUrl;
  final String? readUrl;
  final String? originalReadUrl;
  final String? publishedReadUrl;
  final bool canRestoreOriginal;
  final String? fileName;
  final String? fileHash;
  final String? ocrText;

  bool get isImage {
    final upper = evidenceType.toUpperCase();
    return upper == 'JPG' ||
        upper == 'JPEG' ||
        upper == 'PNG' ||
        upper == 'IMAGE/JPEG' ||
        upper == 'IMAGE/PNG';
  }

  const MyReportEvidence.restoreOriginal(int evidenceId, String this.fileUrl)
    : id = evidenceId,
      evidenceType = '',
      readUrl = null,
      originalReadUrl = null,
      publishedReadUrl = null,
      canRestoreOriginal = false,
      fileName = null,
      fileHash = null,
      ocrText = null,
      _restoreOriginal = true;

  final bool _restoreOriginal;

  Map<String, dynamic> toUpdateJson() => {
    if (_restoreOriginal) ...{
      'evidenceId': id,
      'restoreOriginal': true,
      'fileUrl': fileUrl,
    } else ...{
      if (id != null) 'evidenceId': id,
      'restoreOriginal': false,
      'fileUrl': fileUrl ?? '',
      'evidenceType': evidenceType == 'JPEG' ? 'JPG' : evidenceType,
      if (fileName != null && fileName!.isNotEmpty) 'fileName': fileName,
      if (fileHash != null && fileHash!.isNotEmpty) 'fileHash': fileHash,
    },
  };

  factory MyReportEvidence.fromJson(Map<String, dynamic> json) {
    return MyReportEvidence(
      id: json['id'] is num ? (json['id'] as num).toInt() : null,
      evidenceType: (_asNonEmptyString(json['evidenceType']) ?? 'FILE')
          .toUpperCase(),
      fileUrl: _asNonEmptyString(json['fileUrl']),
      readUrl: _asNonEmptyString(json['readUrl']),
      originalReadUrl: _asNonEmptyString(json['originalReadUrl']),
      publishedReadUrl: _asNonEmptyString(json['publishedReadUrl']),
      canRestoreOriginal: json['canRestoreOriginal'] == true,
      fileName: _asNonEmptyString(json['fileName']),
      fileHash: _asNonEmptyString(json['fileHash']),
      ocrText: _asNonEmptyString(json['ocrText']),
    );
  }
}

class MyReportModerationStep {
  const MyReportModerationStep({
    required this.id,
    required this.action,
    this.reason,
    this.moderatorName,
    required this.createdAt,
  });

  final int id;
  final String action;
  final String? reason;
  final String? moderatorName;
  final DateTime? createdAt;

  String get actionLabel => switch (action.trim().toUpperCase()) {
    'APPROVE' => 'Đã kiểm duyệt',
    'REJECT' => 'Từ chối',
    'IN_REVIEW' => 'Bắt đầu kiểm duyệt',
    'WITHDRAW' => 'Đã thu hồi',
    _ => 'Cập nhật kiểm duyệt',
  };

  factory MyReportModerationStep.fromJson(Map<String, dynamic> json) {
    return MyReportModerationStep(
      id: _asInt(json['id']),
      action: (json['action'] ?? '').toString(),
      reason: _asNonEmptyString(json['reason']),
      moderatorName: _asNonEmptyString(json['moderatorName']),
      createdAt: _parseDateTime(json['createdAt']),
    );
  }
}

class MyReportDetail {
  const MyReportDetail({
    required this.id,
    required this.rawId,
    this.fullHash,
    this.hashId,
    required this.targetType,
    required this.targetValue,
    this.targetSub,
    required this.category,
    this.categoryId,
    this.regionCode,
    this.reportedMessage,
    this.description,
    required this.status,
    required this.createdAt,
    required this.updatedAt,
    this.slaTime,
    this.slaStatus,
    required this.evidences,
    this.hasAudioEvidence = false,
    this.audioRemovalPending = false,
    required this.moderationHistory,
  });

  final String id;
  final int rawId;
  final String? fullHash;
  final String? hashId;
  final MyReportTargetType targetType;
  final String targetValue;
  final String? targetSub;
  final String category;
  final int? categoryId;
  final String? regionCode;
  final String? reportedMessage;
  final String? description;
  final MyReportStatus status;
  final DateTime? createdAt;
  final DateTime? updatedAt;
  final String? slaTime;
  final String? slaStatus;
  final List<MyReportEvidence> evidences;
  final bool hasAudioEvidence;
  final bool audioRemovalPending;
  bool get showAudioEvidence => hasAudioEvidence && !audioRemovalPending;
  final List<MyReportModerationStep> moderationHistory;

  bool get isEditable => status == MyReportStatus.pending;

  factory MyReportDetail.fromJson(Map<String, dynamic> json) {
    final rawId = _asInt(json['rawId']);
    final evidencesRaw = json['evidences'] is List
        ? json['evidences'] as List<dynamic>
        : const <dynamic>[];
    final historyRaw = json['moderationHistory'] is List
        ? json['moderationHistory'] as List<dynamic>
        : const <dynamic>[];

    return MyReportDetail(
      id: _asNonEmptyString(json['id']) ?? '#RPT-$rawId',
      rawId: rawId,
      fullHash: _asNonEmptyString(json['fullHash']),
      hashId: _asNonEmptyString(json['hashId']),
      targetType: MyReportTargetType.fromApi(json['targetType']?.toString()),
      targetValue: _asNonEmptyString(json['targetValue']) ?? 'Không xác định',
      targetSub: _asNonEmptyString(json['targetSub']),
      category: _asNonEmptyString(json['category']) ?? 'Chưa phân loại',
      categoryId: json['categoryId'] is num
          ? (json['categoryId'] as num).toInt()
          : null,
      regionCode: _asNonEmptyString(json['regionCode']),
      reportedMessage: _asNonEmptyString(json['reportedMessage']),
      description: _asNonEmptyString(json['description']),
      status: MyReportStatus.fromApi(json['status']?.toString()),
      createdAt: _parseDateTime(json['createdAt']),
      updatedAt: _parseDateTime(json['updatedAt']),
      slaTime: _asNonEmptyString(json['slaTime']),
      slaStatus: _asNonEmptyString(json['slaStatus']),
      hasAudioEvidence: json['hasAudioEvidence'] == true,
      audioRemovalPending: json['audioRemovalPending'] == true,
      evidences: evidencesRaw
          .whereType<Map<String, dynamic>>()
          .map(MyReportEvidence.fromJson)
          .toList(),
      moderationHistory: historyRaw
          .whereType<Map<String, dynamic>>()
          .map(MyReportModerationStep.fromJson)
          .toList(),
    );
  }
}

int _asInt(Object? value, {int fallback = 0}) {
  if (value is int) return value;
  if (value is num) return value.toInt();
  if (value is String) return int.tryParse(value) ?? fallback;
  return fallback;
}

double _asDouble(Object? value, {double fallback = 0}) {
  if (value is double) return value;
  if (value is num) return value.toDouble();
  if (value is String) return double.tryParse(value) ?? fallback;
  return fallback;
}

String? _asNonEmptyString(Object? value) {
  if (value == null) return null;
  final text = value.toString().trim();
  return text.isEmpty ? null : text;
}

DateTime? _parseDateTime(Object? value) {
  final text = _asNonEmptyString(value);
  if (text == null) return null;
  return DateTime.tryParse(text);
}
