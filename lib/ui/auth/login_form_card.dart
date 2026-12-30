import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../core/theme/app_theme.dart';
import 'google_logo_icon.dart';
import 'login_validation.dart';
import 'login_viewmodel.dart';

class LoginFormCard extends StatefulWidget {
  const LoginFormCard({
    super.key,
    required this.onLoginSuccess,
    required this.onForgotPassword,
    required this.onRegister,
  });

  final VoidCallback onLoginSuccess;
  final VoidCallback onForgotPassword;
  final VoidCallback onRegister;

  @override
  State<LoginFormCard> createState() => _LoginFormCardState();
}

class _LoginFormCardState extends State<LoginFormCard> {
  final _formKey = GlobalKey<FormState>();
  final _identifierController = TextEditingController();
  final _passwordController = TextEditingController();
  final _passwordFocusNode = FocusNode();

  bool _obscurePassword = true;
  AutovalidateMode _autovalidateMode = AutovalidateMode.disabled;

  @override
  void initState() {
    super.initState();
    _loadRememberedIdentifier();
  }

  Future<void> _loadRememberedIdentifier() async {
    final viewModel = context.read<LoginViewModel>();
    final saved = await viewModel.loadRememberedIdentifier();
    if (!mounted || saved == null || saved.isEmpty) {
      return;
    }
    if (_identifierController.text.isEmpty) {
      _identifierController.text = saved;
    }
  }

  @override
  void dispose() {
    _identifierController.dispose();
    _passwordController.dispose();
    _passwordFocusNode.dispose();
    super.dispose();
  }

  Future<void> _handleSubmit() async {
    final form = _formKey.currentState;
    if (form == null) {
      return;
    }
    if (!form.validate()) {
      setState(() {
        _autovalidateMode = AutovalidateMode.onUserInteraction;
      });
      return;
    }

    FocusScope.of(context).unfocus();
    final viewModel = context.read<LoginViewModel>();
    final success = await viewModel.submit(
      identifier: _identifierController.text,
      password: _passwordController.text,
    );
    if (!mounted) {
      return;
    }
    if (success) {
      widget.onLoginSuccess();
    }
  }

  Future<void> _handleGoogleSignIn() async {
    FocusScope.of(context).unfocus();
    final success = await context.read<LoginViewModel>().submitGoogle();
    if (mounted && success) widget.onLoginSuccess();
  }

  @override
  Widget build(BuildContext context) {
    final viewModel = context.watch<LoginViewModel>();
    final baseTheme = Theme.of(context);
    final colors = baseTheme.colorScheme;
    final isDark = baseTheme.brightness == Brightness.dark;
    final emerald = isDark ? const Color(0xFF34D399) : const Color(0xFF059669);
    final errorFg = isDark ? const Color(0xFFFECDD3) : AppTheme.error;
    final errorBg = isDark ? const Color(0x2BF43F5E) : AppTheme.errorSurface;
    final errorBorder = isDark ? const Color(0x4DFB7185) : AppTheme.errorBorder;
    final ctaBg = isDark ? const Color(0xFF10B981) : AppTheme.navy;
    final ctaFg = isDark ? const Color(0xFF020617) : Colors.white;
    final googleBg = isDark ? const Color(0xFF1E293B) : Colors.white;

    final formTheme = baseTheme.copyWith(
      textTheme: baseTheme.textTheme.apply(fontFamily: 'sans-serif'),
    );
    final errorMessage = viewModel.errorMessage;
    final isSubmitting = viewModel.isSubmitting;

    return Theme(
      data: formTheme,
      child: Card(
        margin: EdgeInsets.zero,
        color: colors.surface,
        elevation: 0,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(20),
          side: BorderSide(color: colors.outlineVariant),
        ),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(20, 24, 20, 24),
          child: Form(
            key: _formKey,
            autovalidateMode: _autovalidateMode,
            child: AutofillGroup(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(
                    'Đăng Nhập',
                    style: formTheme.textTheme.headlineMedium?.copyWith(
                      fontFamily: 'sans-serif',
                      color: colors.onSurface,
                      fontWeight: FontWeight.w800,
                      letterSpacing: -0.4,
                    ),
                  ),
                  const SizedBox(height: 20),
                  if (errorMessage != null) ...[
                    Semantics(
                      liveRegion: true,
                      child: Container(
                        padding: const EdgeInsets.all(12),
                        decoration: BoxDecoration(
                          color: errorBg,
                          borderRadius: BorderRadius.circular(12),
                          border: Border.all(color: errorBorder),
                        ),
                        child: Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Padding(
                              padding: const EdgeInsets.only(top: 1),
                              child: Icon(
                                Icons.error_outline,
                                size: 18,
                                color: errorFg,
                              ),
                            ),
                            const SizedBox(width: 8),
                            Expanded(
                              child: Text(
                                errorMessage,
                                style: TextStyle(
                                  fontFamily: 'sans-serif',
                                  fontSize: 13,
                                  fontWeight: FontWeight.w600,
                                  color: errorFg,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                    const SizedBox(height: 16),
                  ],
                  Text(
                    'Số điện thoại hoặc Email',
                    style: TextStyle(
                      fontFamily: 'sans-serif',
                      fontSize: 13,
                      fontWeight: FontWeight.w700,
                      color: colors.onSurface,
                    ),
                  ),
                  const SizedBox(height: 8),
                  TextFormField(
                    key: const ValueKey('login_identifier_field'),
                    controller: _identifierController,
                    enabled: !isSubmitting,
                    style: TextStyle(
                      fontFamily: 'sans-serif',
                      fontSize: 15,
                      color: colors.onSurface,
                    ),
                    keyboardType: TextInputType.emailAddress,
                    textInputAction: TextInputAction.next,
                    autofillHints: const [
                      AutofillHints.username,
                      AutofillHints.email,
                      AutofillHints.telephoneNumber,
                    ],
                    autocorrect: false,
                    onChanged: (_) => viewModel.clearError(),
                    onFieldSubmitted: (_) => _passwordFocusNode.requestFocus(),
                    validator: validateLoginIdentifier,
                    decoration: _fieldDecoration(
                      context,
                      hintText: 'Ví dụ: 0912345678 hoặc email@domain.vn',
                      prefixIcon: Icons.person_outline,
                    ),
                  ),
                  const SizedBox(height: 16),
                  Text(
                    'Mật khẩu bảo mật',
                    style: TextStyle(
                      fontFamily: 'sans-serif',
                      fontSize: 13,
                      fontWeight: FontWeight.w700,
                      color: colors.onSurface,
                    ),
                  ),
                  const SizedBox(height: 8),
                  TextFormField(
                    key: const ValueKey('login_password_field'),
                    controller: _passwordController,
                    focusNode: _passwordFocusNode,
                    enabled: !isSubmitting,
                    style: TextStyle(
                      fontFamily: 'sans-serif',
                      fontSize: 15,
                      color: colors.onSurface,
                    ),
                    obscureText: _obscurePassword,
                    textInputAction: TextInputAction.done,
                    autofillHints: const [AutofillHints.password],
                    autocorrect: false,
                    enableSuggestions: false,
                    onChanged: (_) => viewModel.clearError(),
                    onFieldSubmitted: (_) => _handleSubmit(),
                    validator: validateLoginPassword,
                    decoration: _fieldDecoration(
                      context,
                      hintText: '••••••••••••',
                      prefixIcon: Icons.lock_outline,
                      suffixIcon: IconButton(
                        tooltip: _obscurePassword
                            ? 'Hiện mật khẩu'
                            : 'Ẩn mật khẩu',
                        onPressed: isSubmitting
                            ? null
                            : () {
                                setState(() {
                                  _obscurePassword = !_obscurePassword;
                                });
                              },
                        icon: Icon(
                          _obscurePassword
                              ? Icons.visibility_outlined
                              : Icons.visibility_off_outlined,
                          color: colors.onSurfaceVariant,
                          size: 20,
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(height: 10),
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.center,
                    children: [
                      SizedBox(
                        width: 24,
                        height: 24,
                        child: Checkbox(
                          key: const ValueKey('login_remember_checkbox'),
                          value: viewModel.rememberMe,
                          activeColor: emerald,
                          checkColor: isDark
                              ? const Color(0xFF020617)
                              : Colors.white,
                          side: BorderSide(color: colors.outline, width: 1.5),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(4),
                          ),
                          materialTapTargetSize:
                              MaterialTapTargetSize.shrinkWrap,
                          onChanged: isSubmitting
                              ? null
                              : (value) =>
                                    viewModel.setRememberMe(value ?? false),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: GestureDetector(
                          onTap: isSubmitting
                              ? null
                              : () => viewModel.setRememberMe(
                                  !viewModel.rememberMe,
                                ),
                          child: Text(
                            'Ghi nhớ đăng nhập',
                            style: TextStyle(
                              fontFamily: 'sans-serif',
                              fontSize: 13,
                              color: colors.onSurfaceVariant,
                              height: 1.3,
                            ),
                          ),
                        ),
                      ),
                      TextButton(
                        onPressed: isSubmitting
                            ? null
                            : widget.onForgotPassword,
                        style: TextButton.styleFrom(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 6,
                            vertical: 4,
                          ),
                          minimumSize: Size.zero,
                          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                          foregroundColor: emerald,
                        ),
                        child: const Text(
                          'Quên mật khẩu?',
                          style: TextStyle(
                            fontFamily: 'sans-serif',
                            fontSize: 12,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 18),
                  FilledButton(
                    key: const ValueKey('login_submit_button'),
                    onPressed: isSubmitting ? null : _handleSubmit,
                    style: FilledButton.styleFrom(
                      minimumSize: const Size.fromHeight(52),
                      backgroundColor: ctaBg,
                      foregroundColor: ctaFg,
                      disabledBackgroundColor: ctaBg.withValues(alpha: 0.72),
                      disabledForegroundColor: ctaFg,
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(12),
                      ),
                    ),
                    child: Row(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        if (isSubmitting)
                          SizedBox(
                            width: 18,
                            height: 18,
                            child: CircularProgressIndicator(
                              strokeWidth: 2.2,
                              valueColor: AlwaysStoppedAnimation<Color>(ctaFg),
                            ),
                          )
                        else
                          Icon(
                            Icons.lock_outline,
                            size: 18,
                            color: isDark ? ctaFg : const Color(0xFF34D399),
                          ),
                        const SizedBox(width: 10),
                        Text(
                          isSubmitting ? 'Đang xử lý...' : 'Đăng Nhập',
                          style: const TextStyle(
                            fontFamily: 'sans-serif',
                            fontSize: 16,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                        if (!isSubmitting) ...[
                          const SizedBox(width: 8),
                          const Icon(Icons.arrow_forward, size: 17),
                        ],
                      ],
                    ),
                  ),
                  const SizedBox(height: 18),
                  Row(
                    children: [
                      Expanded(child: Divider(color: colors.outlineVariant)),
                      Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 12),
                        child: Text(
                          'HOẶC TIẾP TỤC VỚI',
                          style: TextStyle(
                            fontFamily: 'sans-serif',
                            fontSize: 11,
                            fontWeight: FontWeight.w700,
                            letterSpacing: 0.9,
                            color: colors.onSurfaceVariant,
                          ),
                        ),
                      ),
                      Expanded(child: Divider(color: colors.outlineVariant)),
                    ],
                  ),
                  const SizedBox(height: 16),
                  OutlinedButton(
                    key: const ValueKey('login_google_button'),
                    onPressed: isSubmitting ? null : _handleGoogleSignIn,
                    style: OutlinedButton.styleFrom(
                      minimumSize: const Size.fromHeight(48),
                      backgroundColor: googleBg,
                      foregroundColor: colors.onSurface,
                      side: BorderSide(color: colors.outlineVariant),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(12),
                      ),
                    ),
                    child: const Row(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        GoogleLogoIcon(size: 19),
                        SizedBox(width: 10),
                        Text(
                          'Đăng nhập với Google',
                          style: TextStyle(
                            fontFamily: 'sans-serif',
                            fontSize: 14,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 20),
                  Wrap(
                    alignment: WrapAlignment.center,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      Text(
                        'Chưa có tài khoản? ',
                        style: TextStyle(
                          fontFamily: 'sans-serif',
                          fontSize: 13.5,
                          color: colors.onSurfaceVariant,
                        ),
                      ),
                      TextButton(
                        onPressed: isSubmitting ? null : widget.onRegister,
                        style: TextButton.styleFrom(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 4,
                            vertical: 2,
                          ),
                          minimumSize: Size.zero,
                          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                          foregroundColor: emerald,
                        ),
                        child: const Text(
                          'Đăng ký ngay',
                          style: TextStyle(
                            fontFamily: 'sans-serif',
                            fontSize: 13.5,
                            fontWeight: FontWeight.w800,
                            decoration: TextDecoration.underline,
                          ),
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  InputDecoration _fieldDecoration(
    BuildContext context, {
    required String hintText,
    required IconData prefixIcon,
    Widget? suffixIcon,
  }) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final isDark = theme.brightness == Brightness.dark;
    final emerald = isDark ? const Color(0xFF34D399) : const Color(0xFF059669);
    final fillColor = isDark ? const Color(0xFF101829) : AppTheme.page;
    final errorFg = isDark ? const Color(0xFFFCA5A5) : AppTheme.error;

    return InputDecoration(
      hintText: hintText,
      hintStyle: TextStyle(
        fontFamily: 'sans-serif',
        fontSize: 14,
        color: colors.onSurfaceVariant.withValues(alpha: 0.72),
      ),
      errorStyle: TextStyle(
        fontFamily: 'sans-serif',
        fontSize: 12,
        color: errorFg,
      ),
      prefixIcon: Icon(prefixIcon, size: 19, color: colors.onSurfaceVariant),
      suffixIcon: suffixIcon,
      filled: true,
      fillColor: fillColor,
      contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 15),
      border: OutlineInputBorder(
        borderRadius: BorderRadius.circular(12),
        borderSide: BorderSide(color: colors.outlineVariant),
      ),
      enabledBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(12),
        borderSide: BorderSide(color: colors.outlineVariant),
      ),
      focusedBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(12),
        borderSide: BorderSide(color: emerald, width: 1.5),
      ),
      errorBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(12),
        borderSide: BorderSide(color: errorFg),
      ),
      focusedErrorBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(12),
        borderSide: BorderSide(color: errorFg, width: 1.5),
      ),
    );
  }
}
