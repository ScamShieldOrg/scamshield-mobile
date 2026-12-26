Uri? parseScamCheckLink(String input) {
  if (RegExp(r'\s').hasMatch(input)) {
    return null;
  }
  final hasScheme = RegExp(
    r'^[a-z][a-z0-9+.-]*://',
    caseSensitive: false,
  ).hasMatch(input);
  final link = Uri.tryParse(hasScheme ? input : 'https://$input');
  if (link == null ||
      (link.scheme != 'https' && link.scheme != 'http') ||
      !link.host.contains('.') ||
      link.host.startsWith('.') ||
      link.host.endsWith('.') ||
      link.host.contains('..') ||
      link.userInfo.isNotEmpty) {
    return null;
  }
  return link;
}

String normalizeScamCheckPhone(String input) =>
    input.replaceAll(RegExp(r'[\s().-]'), '');

bool isScamCheckPhone(String input) {
  var phone = normalizeScamCheckPhone(input);
  if (phone.startsWith('+84')) {
    phone = '0${phone.substring(3)}';
  } else if (phone.startsWith('84') && phone.length >= 11) {
    phone = '0${phone.substring(2)}';
  }
  return RegExp(r'^(?:0[1-9]\d{7,9}|1[89]00\d{4,7})$').hasMatch(phone);
}

String normalizeScamCheckBankAccount(String input) =>
    input.replaceAll(RegExp(r'[\s.-]'), '');

bool isScamCheckBankAccount(String input) =>
    RegExp(r'^\d{6,30}$').hasMatch(normalizeScamCheckBankAccount(input));

enum ScamCheckType {
  text('Tin nhắn', 'Phân tích', 'MESSAGE'),
  url('URL', 'Kiểm tra liên kết', 'URL'),
  phone('Số điện thoại', 'Tra cứu số này', 'PHONE'),
  bankAccount('Tài khoản ngân hàng', 'Tra cứu tài khoản', 'BANK_ACCOUNT');

  const ScamCheckType(this.label, this.submitLabel, this.apiType);

  final String label;
  final String submitLabel;
  final String apiType;

  String? get scopeNote => switch (this) {
    ScamCheckType.phone =>
      'Đối chiếu trực tiếp trong danh sách cảnh báo và tài nguyên đã xác minh.',
    ScamCheckType.bankAccount =>
      'Chỉ tra cứu danh sách cảnh báo và danh bạ xác minh, không dùng AI phán đoán.',
    ScamCheckType.text || ScamCheckType.url => null,
  };
}

class ScamCheckQuickScenario {
  const ScamCheckQuickScenario({
    required this.id,
    required this.label,
    required this.type,
    required this.sample,
  });

  final String id;
  final String label;
  final ScamCheckType type;
  final String sample;
}

const List<ScamCheckQuickScenario> scamCheckQuickScenarios = [
  ScamCheckQuickScenario(
    id: 'bank-sms',
    label: 'SMS',
    type: ScamCheckType.text,
    sample:
        'Vietcombank: Tai khoan cua quy khach se bi khoa trong 24h do chua xac thuc sinh trac hoc. Truy cap https://vcb-xacthuc-vn.xyz ngay de tranh bi phong toa.',
  ),
  ScamCheckQuickScenario(
    id: 'phishing-url',
    label: 'URL',
    type: ScamCheckType.url,
    sample: 'https://nhanqua-shopee-2026.xyz/claim',
  ),
  ScamCheckQuickScenario(
    id: 'unknown-phone',
    label: 'SĐT',
    type: ScamCheckType.phone,
    sample: '0912 345 678',
  ),
  ScamCheckQuickScenario(
    id: 'bank-account',
    label: 'STK',
    type: ScamCheckType.bankAccount,
    sample: '1903 6281 9283 01',
  ),
];

const scamCheckInputLimit = 10000;

const _knownTlds =
    'com|net|org|info|biz|vn|io|co|me|to|cc|tv|xyz|top|vip|shop|online|site|'
    'club|app|link|live|store|asia|tk|ml|ga|cf|gq|icu|cyou|bond|sbs|click|fun|'
    'pro|win|bet|best|life|world|today|news|space|website|tech|dev|ly|gl|gd|in|'
    'us|uk|cn|ru';
const _domain = r'(?:[a-z0-9](?:[a-z0-9-]*[a-z0-9])?\.)+';
const _explicitUrl =
    r'''[Hh][Tt][Tt][Pp][Ss]?://[^\s<>"']+|[Ww][Ww][Ww]\.[^\s<>"']+''';
const _urlPath = r'''(?:/[^\s<>"']*)?''';

final _invisibleFormatChars = RegExp(
  r'[\u200B-\u200F\u202A-\u202E\u2060-\u2069\uFEFF]',
);
final _unicodeSpaces = RegExp(r'[\u00A0\u202F]');
final _unicodeDashes = RegExp(r'[\u2010-\u2015\u2212]');

String sanitizeScamCheckInput(String input) => input
    .replaceAll(_invisibleFormatChars, '')
    .replaceAll(_unicodeSpaces, ' ')
    .replaceAll(_unicodeDashes, '-');

final _messageLinks = RegExp(
  '$_explicitUrl|${r'(?<![\w@.])'}$_domain(?:$_knownTlds)${r'\b'}$_urlPath',
);
final _messagePhones = RegExp(
  r'(?<!\d)(?:(?:\+84|0)[35789](?:[\s.-]?\d){8}|(?:1800|1900)(?:[\s.-]?\d){4,6})(?!\d)',
);
final _standaloneUrl = RegExp(
  '^(?:$_explicitUrl|$_domain(?:$_knownTlds)$_urlPath)\$',
  caseSensitive: false,
);
final _standalonePhone = RegExp(
  r'^(?:(?:\+84|84|0)[35789]\d{8}|02\d{9}|1[89]00\d{4,6})$',
);
final _phoneCharacters = RegExp(r'^[+\d\s.()-]+$');
final _whitespace = RegExp(r'\s');
final _lineBreak = RegExp(r'[\r\n]');

Uri? _parseWebCheckUrl(String input) {
  if (_whitespace.hasMatch(input)) return null;
  final url = Uri.tryParse(input.contains('://') ? input : 'https://$input');
  if (url == null ||
      (url.scheme != 'http' && url.scheme != 'https') ||
      !url.host.contains('.') ||
      url.port > 65535 ||
      RegExp(r'''[<>%"']''').hasMatch(url.host)) {
    return null;
  }
  return url;
}

ScamCheckType inferCheckTypeFromContent(String content) {
  final input = sanitizeScamCheckInput(content).trim();
  if (input.isEmpty || _lineBreak.hasMatch(input)) return ScamCheckType.text;
  if (!input.contains('@') &&
      _standaloneUrl.hasMatch(input) &&
      _parseWebCheckUrl(input) != null) {
    return ScamCheckType.url;
  }
  if (_phoneCharacters.hasMatch(input)) {
    var normalized = normalizeScamCheckPhone(input);
    if (normalized.startsWith('+840')) {
      normalized = '0${normalized.substring(4)}';
    }
    if (_standalonePhone.hasMatch(normalized)) {
      return ScamCheckType.phone;
    }
  }
  if (isScamCheckBankAccount(input)) return ScamCheckType.bankAccount;
  return ScamCheckType.text;
}

String? getScamCheckFormatError(String content, ScamCheckType type) {
  final input = content.trim();
  if (input.isEmpty) return null;
  if (input.length > scamCheckInputLimit) {
    return 'Nội dung vượt quá giới hạn 10.000 ký tự.';
  }

  switch (type) {
    case ScamCheckType.text:
      return null;
    case ScamCheckType.url:
      final url = _parseWebCheckUrl(input);
      return url == null || url.userInfo.isNotEmpty
          ? 'Đường dẫn chưa hợp lệ (ví dụ: https://example.com hoặc domain.vn).'
          : null;
    case ScamCheckType.phone:
      var phone = normalizeScamCheckPhone(input);
      if (phone.startsWith('+84')) {
        phone = '0${phone.substring(3)}';
      } else if (phone.startsWith('84') && phone.length >= 11) {
        phone = '0${phone.substring(2)}';
      }
      return RegExp(r'^(?:0\d{8,10}|1[89]00\d{4,7})$').hasMatch(phone)
          ? null
          : 'Số điện thoại chưa đúng định dạng (ví dụ: 0912 345 678, +84 912 345 678 hoặc 1900 1234).';
    case ScamCheckType.bankAccount:
      return isScamCheckBankAccount(input)
          ? null
          : 'Số tài khoản cần gồm 6 đến 30 chữ số (có thể cách bằng dấu cách, chấm hoặc gạch nối).';
  }
}

Iterable<RegExpMatch> scamCheckMessageSignals(String input) => RegExp(
  '${_messageLinks.pattern}|${r'(?<![\w+])(?:0\d{9,10}|\+84\d{9,10})(?!\d)'}',
  caseSensitive: false,
).allMatches(input);

({int links, int phones}) countScamCheckIndicators(String input) {
  final clean = sanitizeScamCheckInput(input);
  return (
    links: _messageLinks
        .allMatches(clean)
        .map((match) => match[0])
        .toSet()
        .length,
    phones: _messagePhones.allMatches(clean).length,
  );
}
