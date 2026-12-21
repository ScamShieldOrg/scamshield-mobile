import '../../data/services/scam_check_service.dart';
import '../shared/tier2_analysis_model.dart';
import 'scam_check_validation.dart';

String _normalizeDemoValue(ScamCheckType type, String value) {
  final trimmed = value.trim();
  if (type == ScamCheckType.phone || type == ScamCheckType.bankAccount) {
    return trimmed.replaceAll(RegExp(r'[\s.()-]'), '');
  }
  return trimmed;
}

ScamCheckQuickScenario? _matchQuickScenario(
  ScamCheckType type,
  String content,
) {
  final normalized = _normalizeDemoValue(type, content);
  if (normalized.isEmpty) return null;
  for (final scenario in scamCheckQuickScenarios) {
    if (scenario.type == type &&
        _normalizeDemoValue(type, scenario.sample) == normalized) {
      return scenario;
    }
  }
  return null;
}

bool isScamCheckQuickDemo(ScamCheckType type, String content) =>
    _matchQuickScenario(type, content) != null;

ScamCheckResult? findScamCheckQuickDemo(ScamCheckType type, String content) {
  final matched = _matchQuickScenario(type, content);
  if (matched == null) return null;
  return _buildDemoResult(matched.id);
}

ScamCheckResult _buildDemoResult(String scenarioId) {
  switch (scenarioId) {
    case 'bank-sms':
      return (
        technical: (
          model: 'ScamShield Demo',
          elapsedMs: 12,
          aiVerdict: 'DANGEROUS',
          consensus: null,
          synthesis: null,
        ),
        tier2Analysis: const Tier2AnalysisData(
          tierExecuted: 1,
          leadModel: 'ScamShield Demo',
          elapsedMs: 12,
          aiVerdict: 'DANGEROUS',
          detectedUrls: ['https://vcb-xacthuc-vn.xyz'],
          isOfficialUrl: false,
          detectedPhones: [],
          isOfficialHotline: false,
          urgencyKeywords: ['bi khoa trong 24h', 'ngay', 'phong toa'],
        ),
        verdict: 'DANGEROUS',
        decidedByStage: 'TIER1_DEMO',
        matchedIndicator: null,
        explanation:
            'Mẫu thử nhanh (không tốn lượt): Tin nhắn giả mạo ngân hàng đe dọa khóa tài khoản trong 24h và dẫn tới đường dẫn ngoài danh bạ chính thức (vcb-xacthuc-vn.xyz).',
        guidance:
            'Tuyệt đối không nhấp vào liên kết lạ, không nhập mật khẩu hay mã OTP. Liên hệ trực tiếp tổng đài chính thức của ngân hàng để kiểm chứng.',
        urgencyKeywords: const ['bi khoa trong 24h', 'ngay', 'phong toa'],
        technicalExplanation: null,
        confidence: 0.94,
        riskScore: 92,
        scamType: 'Giả mạo ngân hàng (Phishing SMS)',
        recommendations: const [
          'Tuyệt đối không truy cập đường dẫn vcb-xacthuc-vn.xyz hoặc cung cấp mã OTP.',
          'Kiểm tra trạng thái tài khoản trực tiếp trên ứng dụng chính thức của ngân hàng.',
          'Chặn số gửi tin và báo cáo nếu bạn nhận được tin nhắn tương tự ngoài thực tế.',
        ],
      );

    case 'phishing-url':
      return (
        technical: (
          model: 'ScamShield Demo',
          elapsedMs: 10,
          aiVerdict: 'DANGEROUS',
          consensus: null,
          synthesis: null,
        ),
        tier2Analysis: const Tier2AnalysisData(
          tierExecuted: 1,
          leadModel: 'ScamShield Demo',
          elapsedMs: 10,
          aiVerdict: 'DANGEROUS',
          detectedUrls: ['https://nhanqua-shopee-2026.xyz/claim'],
          isOfficialUrl: false,
          detectedPhones: [],
          isOfficialHotline: false,
          urgencyKeywords: [],
        ),
        verdict: 'DANGEROUS',
        decidedByStage: 'TIER1_DEMO',
        matchedIndicator: null,
        explanation:
            'Mẫu thử nhanh (không tốn lượt): Đường dẫn sử dụng tên miền .xyz giả mạo chương trình nhận quà thương hiệu nhằm đánh cắp thông tin đăng nhập.',
        guidance:
            'Không truy cập, không nhập tài khoản hoặc thông tin thanh toán trên đường dẫn nhận quà không chính thống.',
        urgencyKeywords: const [],
        technicalExplanation: null,
        confidence: 0.91,
        riskScore: 88,
        scamType: 'Liên kết giả mạo khuyến mãi / nhận quà',
        recommendations: const [
          'Không truy cập đường dẫn và không tải bất kỳ tệp nào từ trang này.',
          'Chỉ kiểm tra chương trình khuyến mãi trực tiếp trên ứng dụng hoặc website chính thức.',
          'Nếu đã lỡ đăng nhập, hãy đổi mật khẩu ngay và bật xác thực 2 bước (2FA).',
        ],
      );

    case 'unknown-phone':
      return (
        technical: (
          model: 'ScamShield Demo',
          elapsedMs: 8,
          aiVerdict: 'SUSPICIOUS',
          consensus: null,
          synthesis: null,
        ),
        tier2Analysis: const Tier2AnalysisData(
          tierExecuted: 1,
          leadModel: 'ScamShield Demo',
          elapsedMs: 8,
          aiVerdict: 'SUSPICIOUS',
          detectedUrls: [],
          isOfficialUrl: false,
          detectedPhones: ['0912 345 678'],
          isOfficialHotline: false,
          urgencyKeywords: [],
        ),
        verdict: 'SUSPICIOUS',
        decidedByStage: 'TIER1_DEMO',
        matchedIndicator: null,
        explanation:
            'Mẫu thử nhanh (không tốn lượt): Đây là đầu số di động cá nhân, không phải tổng đài xác minh của ngân hàng hay cơ quan nhà nước.',
        guidance:
            'Xác minh lại danh tính người gọi qua kênh chính thức trước khi cung cấp thông tin cá nhân hoặc chuyển tiền.',
        urgencyKeywords: const [],
        technicalExplanation: null,
        confidence: 0.78,
        riskScore: 68,
        scamType: 'Số điện thoại cá nhân cần cảnh giác',
        recommendations: const [
          'Xác minh lại danh tính người gọi qua kênh độc lập trước khi làm theo hướng dẫn.',
          'Cảnh giác nếu người gọi tự xưng cơ quan nhà nước, ngân hàng hoặc yêu cầu chuyển tiền gấp.',
          'Không cài đặt ứng dụng lạ hoặc cung cấp mã OTP qua điện thoại.',
        ],
      );

    case 'bank-account':
    default:
      return (
        technical: (
          model: 'ScamShield Demo',
          elapsedMs: 6,
          aiVerdict: 'UNKNOWN',
          consensus: null,
          synthesis: null,
        ),
        tier2Analysis: null,
        verdict: 'UNKNOWN',
        decidedByStage: 'TIER1_DEMO',
        matchedIndicator: null,
        explanation:
            'Mẫu thử nhanh (không tốn lượt): Số tài khoản chưa có trong danh sách cảnh báo hoặc danh bạ đối tác xác minh. Hệ thống chỉ đối chiếu danh bạ và không dùng AI phán đoán số tài khoản.',
        guidance:
            'Kiểm chứng lại tên chủ tài khoản và mục đích giao dịch qua kênh độc lập trước khi chuyển tiền.',
        urgencyKeywords: const [],
        technicalExplanation: null,
        confidence: null,
        riskScore: null,
        scamType: null,
        recommendations: const [],
      );
  }
}
