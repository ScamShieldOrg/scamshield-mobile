import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import '../../app/auth_state.dart';
import '../../data/models/api_exception.dart';
import '../../data/repositories/auth_repository.dart';
import '../../data/services/google_account_service.dart';
import 'google_logo_icon.dart';
import 'registration_validation.dart';

class RegisterScreen extends StatefulWidget {
  const RegisterScreen({super.key});

  @override
  State<RegisterScreen> createState() => _RegisterScreenState();
}

class _RegisterScreenState extends State<RegisterScreen> {
  final _form = GlobalKey<FormState>();
  final _name = TextEditingController();
  final _phone = TextEditingController();
  final _otp = TextEditingController();
  final _email = TextEditingController();
  final _password = TextEditingController();
  final _confirmation = TextEditingController();
  GoogleAccount? _google;
  bool _agreed = false;
  bool _receiveAlerts = false;
  bool _busy = false;
  String? _message;

  @override
  void dispose() {
    for (final controller in [
      _name,
      _phone,
      _otp,
      _email,
      _password,
      _confirmation,
    ]) {
      controller.dispose();
    }
    super.dispose();
  }

  Future<void> _chooseGoogle() => _run(() async {
    final account = await GoogleAccountService.selectAccount();
    if (mounted && account != null) setState(() => _google = account);
  });

  Future<void> _register() async {
    if (_busy) return;
    final valid = _form.currentState!.validate();
    if (!valid || !_agreed) return;
    FocusScope.of(context).unfocus();
    final repository = context.read<AuthRepository>();
    final authState = context.read<AuthState>();
    await _run(() async {
      final session = await repository.register(
        phone: _phone.text.trim(),
        otp: _otp.text.trim(),
        fullName: _name.text.trim(),
        email: _email.text.trim(),
        password: _password.text,
        agreeTerms: _agreed,
        receiveAlerts: _receiveAlerts,
        googleIdToken: _google?.idToken,
        googleEmail: _google?.email,
      );
      if (!mounted) return;
      if (session != null) authState.setAuthenticatedSession(session);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            session == null
                ? 'Đã tạo tài khoản. Bạn có thể đăng nhập ngay.'
                : 'Đăng ký và đăng nhập thành công.',
          ),
        ),
      );
      Navigator.of(context).pop(session != null);
    });
  }

  Future<void> _run(Future<void> Function() action) async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _message = null;
    });
    try {
      await action();
    } on ApiException catch (error) {
      if (mounted) setState(() => _message = error.message);
    } catch (_) {
      if (mounted)
        setState(
          () => _message = 'Không hoàn tất được yêu cầu. Vui lòng thử lại.',
        );
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final google = _google;
    return Scaffold(
      appBar: AppBar(title: const Text('Đăng ký tài khoản')),
      body: SafeArea(
        top: false,
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 480),
            child: ListView(
              keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
              padding: const EdgeInsets.fromLTRB(16, 16, 16, 24),
              children: [
                Container(
                  padding: const EdgeInsets.all(20),
                  decoration: BoxDecoration(
                    color: colors.primary,
                    borderRadius: BorderRadius.circular(16),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Icon(
                        Icons.shield_outlined,
                        color: colors.onPrimary,
                        size: 26,
                      ),
                      const SizedBox(height: 12),
                      Text(
                        google == null
                            ? 'Tạo tài khoản cá nhân'
                            : 'Hoàn tất đăng ký Google',
                        style: theme.textTheme.headlineSmall?.copyWith(
                          color: colors.onPrimary,
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                      const SizedBox(height: 6),
                      Text(
                        google == null
                            ? 'Lưu lịch sử kiểm tra và gửi báo cáo lừa đảo.'
                            : 'Xác thực số điện thoại để tạo tài khoản.',
                        style: theme.textTheme.bodyMedium?.copyWith(
                          color: colors.onPrimary,
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 16),
                if (google == null)
                  OutlinedButton.icon(
                    onPressed: _busy ? null : _chooseGoogle,
                    style: OutlinedButton.styleFrom(
                      minimumSize: const Size(0, 48),
                      backgroundColor: colors.surface,
                      side: BorderSide(color: colors.outlineVariant),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(12),
                      ),
                    ),
                    icon: const GoogleLogoIcon(size: 18),
                    label: const Text('Đăng ký bằng Google'),
                  )
                else
                  Card.outlined(
                    margin: EdgeInsets.zero,
                    child: ListTile(
                      leading: const GoogleLogoIcon(size: 20),
                      title: Text(google.name ?? google.email),
                      subtitle: google.name == null ? null : Text(google.email),
                      trailing: IconButton(
                        tooltip: 'Dùng biểu mẫu cá nhân',
                        onPressed: _busy
                            ? null
                            : () => setState(() => _google = null),
                        icon: const Icon(Icons.close),
                      ),
                    ),
                  ),
                if (google == null) ...[
                  const SizedBox(height: 16),
                  Row(
                    children: [
                      const Expanded(child: Divider()),
                      Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 12),
                        child: Text(
                          'Hoặc đăng ký bằng email',
                          style: theme.textTheme.labelMedium?.copyWith(
                            color: colors.onSurfaceVariant,
                          ),
                        ),
                      ),
                      const Expanded(child: Divider()),
                    ],
                  ),
                ],
                const SizedBox(height: 20),
                AutofillGroup(
                  child: Form(
                    key: _form,
                    autovalidateMode: AutovalidateMode.onUserInteraction,
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        if (google == null) ...[
                          _sectionTitle(context, 'Thông tin cá nhân'),
                          _field(
                            _name,
                            'Họ và tên',
                            Icons.person_outline,
                            RegistrationValidation.name,
                            hints: const [AutofillHints.name],
                          ),
                        ],
                        _sectionTitle(context, 'Xác thực số điện thoại'),
                        _field(
                          _phone,
                          'Số điện thoại',
                          Icons.phone_outlined,
                          RegistrationValidation.phone,
                          hints: const [AutofillHints.telephoneNumberNational],
                          keyboard: TextInputType.phone,
                          length: 10,
                        ),
                        _field(
                          _otp,
                          'Mã xác thực OTP',
                          Icons.sms_outlined,
                          RegistrationValidation.otp,
                          hints: const [AutofillHints.oneTimeCode],
                          length: 6,
                        ),
                        const SizedBox(height: 16),
                        if (google == null) ...[
                          _sectionTitle(context, 'Thông tin đăng nhập'),
                          _field(
                            _email,
                            'Địa chỉ email',
                            Icons.email_outlined,
                            RegistrationValidation.email,
                            hints: const [AutofillHints.email],
                            keyboard: TextInputType.emailAddress,
                          ),
                          _PasswordField(
                            controller: _password,
                            label: 'Mật khẩu',
                            enabled: !_busy,
                            validator: RegistrationValidation.password,
                          ),
                          _PasswordField(
                            controller: _confirmation,
                            label: 'Xác nhận mật khẩu',
                            enabled: !_busy,
                            validator: (value) =>
                                RegistrationValidation.confirmation(
                                  value,
                                  _password.text,
                                ),
                          ),
                        ],
                        Material(
                          color: colors.surface,
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(12),
                            side: BorderSide(color: colors.outlineVariant),
                          ),
                          clipBehavior: Clip.antiAlias,
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              FormField<bool>(
                                initialValue: _agreed,
                                validator: (_) => _agreed
                                    ? null
                                    : 'Bạn cần đồng ý để tiếp tục.',
                                builder: (field) => Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    CheckboxListTile(
                                      contentPadding:
                                          const EdgeInsets.symmetric(
                                            horizontal: 12,
                                            vertical: 4,
                                          ),
                                      controlAffinity:
                                          ListTileControlAffinity.leading,
                                      title: const _RequiredLabel(
                                        'Tôi đồng ý với điều khoản sử dụng và cam kết bảo mật Zero-PII.',
                                      ),
                                      value: _agreed,
                                      onChanged: _busy
                                          ? null
                                          : (value) {
                                              setState(
                                                () => _agreed = value ?? false,
                                              );
                                              field.didChange(_agreed);
                                            },
                                    ),
                                    if (field.errorText case final error?)
                                      Padding(
                                        padding: const EdgeInsets.fromLTRB(
                                          16,
                                          0,
                                          16,
                                          12,
                                        ),
                                        child: Semantics(
                                          liveRegion: true,
                                          child: Text(
                                            error,
                                            style: TextStyle(
                                              color: colors.error,
                                            ),
                                          ),
                                        ),
                                      ),
                                  ],
                                ),
                              ),
                              Divider(
                                height: 1,
                                indent: 16,
                                endIndent: 16,
                                color: colors.outlineVariant,
                              ),
                              CheckboxListTile(
                                contentPadding: const EdgeInsets.symmetric(
                                  horizontal: 12,
                                  vertical: 4,
                                ),
                                controlAffinity:
                                    ListTileControlAffinity.leading,
                                title: const Text(
                                  'Nhận cảnh báo sớm về các chiêu trò lừa đảo mới qua Email và SMS.',
                                ),
                                value: _receiveAlerts,
                                onChanged: _busy
                                    ? null
                                    : (value) => setState(
                                        () => _receiveAlerts = value ?? false,
                                      ),
                              ),
                            ],
                          ),
                        ),
                        if (_message case final message?) ...[
                          const SizedBox(height: 8),
                          Semantics(
                            liveRegion: true,
                            child: Text(
                              message,
                              style: TextStyle(color: colors.error),
                            ),
                          ),
                        ],
                        const SizedBox(height: 16),
                        if (_busy) const LinearProgressIndicator(),
                        FilledButton(
                          style: FilledButton.styleFrom(
                            minimumSize: const Size(0, 52),
                          ),
                          onPressed: _busy ? null : _register,
                          child: Text(
                            google == null
                                ? 'Tạo tài khoản'
                                : 'Hoàn tất đăng ký',
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _sectionTitle(BuildContext context, String title) => Padding(
    padding: const EdgeInsets.only(bottom: 10),
    child: Semantics(
      header: true,
      child: Text(
        title,
        style: Theme.of(
          context,
        ).textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w800),
      ),
    ),
  );

  Widget _field(
    TextEditingController controller,
    String label,
    IconData icon,
    FormFieldValidator<String> validator, {
    required Iterable<String> hints,
    int? length,
    TextInputType? keyboard,
  }) => Padding(
    padding: const EdgeInsets.only(bottom: 12),
    child: TextFormField(
      controller: controller,
      enabled: !_busy,
      keyboardType: keyboard ?? (length == null ? null : TextInputType.number),
      textInputAction: TextInputAction.next,
      autofillHints: hints,
      inputFormatters: length == null
          ? null
          : [
              FilteringTextInputFormatter.digitsOnly,
              LengthLimitingTextInputFormatter(length),
            ],
      decoration: InputDecoration(
        label: _RequiredLabel(label),
        prefixIcon: Icon(icon),
        filled: true,
        fillColor: Theme.of(context).colorScheme.surface,
        border: OutlineInputBorder(borderRadius: BorderRadius.circular(12)),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(12),
          borderSide: BorderSide(
            color: Theme.of(context).colorScheme.outlineVariant,
          ),
        ),
        errorMaxLines: 2,
      ),
      validator: validator,
    ),
  );
}

class _PasswordField extends StatefulWidget {
  const _PasswordField({
    required this.controller,
    required this.label,
    required this.enabled,
    required this.validator,
  });

  final TextEditingController controller;
  final String label;
  final bool enabled;
  final FormFieldValidator<String> validator;

  @override
  State<_PasswordField> createState() => _PasswordFieldState();
}

class _PasswordFieldState extends State<_PasswordField> {
  bool _obscured = true;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(bottom: 12),
    child: TextFormField(
      controller: widget.controller,
      enabled: widget.enabled,
      obscureText: _obscured,
      autocorrect: false,
      enableSuggestions: false,
      autofillHints: const [AutofillHints.newPassword],
      textInputAction: TextInputAction.next,
      validator: widget.validator,
      decoration: InputDecoration(
        label: _RequiredLabel(widget.label),
        filled: true,
        fillColor: Theme.of(context).colorScheme.surface,
        border: OutlineInputBorder(borderRadius: BorderRadius.circular(12)),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(12),
          borderSide: BorderSide(
            color: Theme.of(context).colorScheme.outlineVariant,
          ),
        ),
        errorMaxLines: 2,
        prefixIcon: const Icon(Icons.lock_outline),
        suffixIcon: IconButton(
          tooltip: _obscured ? 'Hiện mật khẩu' : 'Ẩn mật khẩu',
          onPressed: widget.enabled
              ? () => setState(() => _obscured = !_obscured)
              : null,
          icon: Icon(
            _obscured
                ? Icons.visibility_outlined
                : Icons.visibility_off_outlined,
          ),
        ),
      ),
    ),
  );
}

class _RequiredLabel extends StatelessWidget {
  const _RequiredLabel(this.label);

  final String label;

  @override
  Widget build(BuildContext context) => Text.rich(
    TextSpan(
      text: label,
      children: [
        TextSpan(
          text: ' *',
          semanticsLabel: ', bắt buộc',
          style: TextStyle(color: Theme.of(context).colorScheme.error),
        ),
      ],
    ),
  );
}
