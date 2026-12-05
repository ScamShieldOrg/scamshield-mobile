abstract final class RegistrationValidation {
  static final _phone = RegExp(r'^0\d{9}$');
  static final _otp = RegExp(r'^\d{6}$');
  static final _email = RegExp(r'^[^\s@]+@[^\s@]+\.[^\s@]+$');

  static String? name(String? value) => (value?.trim().length ?? 0) >= 2
      ? null
      : 'Nhập họ và tên (ít nhất 2 ký tự).';

  static String? phone(String? value) => _phone.hasMatch(value ?? '')
      ? null
      : 'Nhập 10 chữ số, bắt đầu bằng số 0.';

  static String? otp(String? value) =>
      _otp.hasMatch(value ?? '') ? null : 'Nhập mã OTP gồm 6 chữ số.';

  static String? email(String? value) => _email.hasMatch(value?.trim() ?? '')
      ? null
      : 'Nhập địa chỉ email hợp lệ.';

  static String? password(String? value) =>
      (value?.length ?? 0) >= 6 ? null : 'Mật khẩu cần ít nhất 6 ký tự.';

  static String? confirmation(String? value, String password) =>
      value != null && value.isNotEmpty && value == password
      ? null
      : 'Mật khẩu xác nhận không khớp.';
}
