import 'package:flutter/material.dart';

import '../../app/android_permissions.dart';
import '../../core/theme/app_theme.dart';
import '../shared/scamshield_logo.dart';

class TermsConsentScreen extends StatefulWidget {
  const TermsConsentScreen({
    super.key,
    required this.controller,
    this.onConfirmed,
  });

  final AndroidPermissionController controller;
  final VoidCallback? onConfirmed;

  @override
  State<TermsConsentScreen> createState() => _TermsConsentScreenState();
}

class _TermsConsentScreenState extends State<TermsConsentScreen> {
  late bool _isRevokedMode;
  bool _termsChecked = false;
  bool _awaitingSettingsReturn = false;
  bool _submitting = false;
  String? _errorMessage;

  @override
  void initState() {
    super.initState();
    final initial = widget.controller.snapshot;
    _isRevokedMode =
        initial != null &&
        initial.termsAccepted &&
        !initial.hasMandatoryPermissions;
    widget.controller.addListener(_handleControllerChanged);
  }

  @override
  void didUpdateWidget(covariant TermsConsentScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.controller != widget.controller) {
      oldWidget.controller.removeListener(_handleControllerChanged);
      widget.controller.addListener(_handleControllerChanged);
    }
  }

  @override
  void dispose() {
    widget.controller.removeListener(_handleControllerChanged);
    super.dispose();
  }

  String _formatMissingList(List<String> labels) {
    if (labels.isEmpty) return 'quyền bảo vệ cần thiết';
    if (labels.length == 1) return labels.first;
    return '${labels.sublist(0, labels.length - 1).join(', ')} và ${labels.last}';
  }

  void _handleControllerChanged() {
    if (!mounted) return;
    final snapshot = widget.controller.snapshot;
    if (snapshot == null) return;

    if (!snapshot.hasMandatoryPermissions) {
      var nextChecked = _termsChecked;
      var nextAwaiting = _awaitingSettingsReturn;
      var nextError = _errorMessage;
      var changed = false;

      if (nextChecked) {
        nextChecked = false;
        changed = true;
      }
      if (nextAwaiting && !widget.controller.requestInFlight) {
        nextAwaiting = false;
        final missing = _formatMissingList(snapshot.missingMandatoryLabels);
        nextError =
            'Chưa đủ quyền $missing. Hãy đánh dấu lại ô đồng ý để mở Cài đặt Android và bật đủ quyền.';
        changed = true;
      }
      if (changed) {
        setState(() {
          _termsChecked = nextChecked;
          _awaitingSettingsReturn = nextAwaiting;
          _errorMessage = nextError;
        });
      }
      return;
    }

    if (_awaitingSettingsReturn || _errorMessage != null) {
      setState(() {
        if (_awaitingSettingsReturn) {
          _termsChecked = true;
          _awaitingSettingsReturn = false;
        }
        _errorMessage = null;
      });
    }
  }

  Future<void> _onCheckboxChanged(bool? nextValue) async {
    if (_submitting || widget.controller.requestInFlight) return;
    final wantChecked = nextValue == true;
    if (!wantChecked) {
      setState(() {
        _termsChecked = false;
        _awaitingSettingsReturn = false;
      });
      return;
    }

    final current = widget.controller.snapshot;
    if (current != null && current.hasMandatoryPermissions) {
      setState(() {
        _termsChecked = true;
        _awaitingSettingsReturn = false;
        _errorMessage = null;
      });
      return;
    }

    setState(() {
      _submitting = true;
      _errorMessage = null;
    });

    final updated = await widget.controller.requestMandatoryPermissions();
    if (!mounted) return;

    if (updated.hasMandatoryPermissions) {
      setState(() {
        _submitting = false;
        _termsChecked = true;
        _awaitingSettingsReturn = false;
        _errorMessage = null;
      });
      return;
    }

    final missing = _formatMissingList(updated.missingMandatoryLabels);
    if (updated.openedSettings) {
      setState(() {
        _submitting = false;
        _termsChecked = false;
        _awaitingSettingsReturn = true;
        _errorMessage =
            'Quyền $missing đang bị khóa trên thiết bị. Vui lòng bật quyền trong Cài đặt Android rồi quay lại ứng dụng.';
      });
      return;
    }

    setState(() {
      _submitting = false;
      _termsChecked = false;
      _awaitingSettingsReturn = false;
      _errorMessage = updated.hasMandatoryPermanentlyDenied
          ? 'Cần cấp quyền $missing để tiếp tục. Đánh dấu lại ô đồng ý để mở Cài đặt Android.'
          : 'Bạn chưa cấp quyền $missing. Hãy đánh dấu lại ô đồng ý và chọn Cho phép.';
    });
  }

  Future<void> _onConfirmPressed() async {
    final current = widget.controller.snapshot;
    if (_submitting ||
        widget.controller.requestInFlight ||
        !_termsChecked ||
        current == null ||
        !current.hasMandatoryPermissions) {
      return;
    }

    setState(() {
      _submitting = true;
      _errorMessage = null;
    });
    final updated = await widget.controller.confirmTerms();
    if (!mounted) return;
    if (!updated.hasMandatoryPermissions) {
      final missing = _formatMissingList(updated.missingMandatoryLabels);
      setState(() {
        _submitting = false;
        _termsChecked = false;
        _errorMessage =
            'Thiếu quyền $missing. Vui lòng đánh dấu lại ô đồng ý để cấp quyền.';
      });
      return;
    }
    setState(() => _submitting = false);
    widget.onConfirmed?.call();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final isDark = theme.brightness == Brightness.dark;
    final surfaceBg = isDark ? const Color(0xFF171F30) : Colors.white;
    final borderColor = isDark ? const Color(0xFF2B3850) : AppTheme.border;
    final subtleBg = isDark ? const Color(0xFF1C273D) : AppTheme.muted;

    return AnimatedBuilder(
      animation: widget.controller,
      builder: (context, _) {
        final snapshot =
            widget.controller.snapshot ?? AndroidPermissionSnapshot.unsupported;
        final isRevokedReturn =
            _isRevokedMode ||
            (snapshot.termsAccepted && !snapshot.hasMandatoryPermissions);
        final busy = _submitting || widget.controller.requestInFlight;
        final canConfirm =
            _termsChecked && snapshot.hasMandatoryPermissions && !busy;

        return PopScope(
          canPop: false,
          child: Scaffold(
            body: SafeArea(
              bottom: false,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Expanded(
                    child: SingleChildScrollView(
                      padding: const EdgeInsets.fromLTRB(20, 28, 20, 24),
                      child: Center(
                        child: ConstrainedBox(
                          constraints: const BoxConstraints(maxWidth: 540),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              const Align(
                                alignment: Alignment.centerLeft,
                                child: ScamShieldLogo(size: 52),
                              ),
                              const SizedBox(height: 18),
                              Text(
                                isRevokedReturn
                                    ? 'Khôi phục quyền bảo vệ'
                                    : 'Điều khoản và quyền bảo vệ',
                                style: theme.textTheme.headlineSmall?.copyWith(
                                  color: colors.primary,
                                  fontWeight: FontWeight.w800,
                                  letterSpacing: -0.5,
                                  height: 1.2,
                                ),
                              ),
                              const SizedBox(height: 10),
                              Text(
                                isRevokedReturn
                                    ? 'Một số quyền bảo vệ cốt lõi vừa bị tắt trên thiết bị. Hãy đánh dấu ô đồng ý bên dưới để cấp lại quyền và tiếp tục sử dụng ScamShield.'
                                    : 'ScamShield cần quyền cốt lõi để cảnh báo tin nhắn giả mạo và gửi thông báo nguy cơ lừa đảo kịp thời trên thiết bị của bạn.',
                                style: theme.textTheme.bodyMedium?.copyWith(
                                  color: colors.onSurfaceVariant,
                                  height: 1.5,
                                ),
                              ),
                              const SizedBox(height: 24),
                              Text(
                                'Điều khoản sử dụng và bảo mật Zero-PII',
                                style: theme.textTheme.titleMedium?.copyWith(
                                  fontWeight: FontWeight.w700,
                                  color: colors.onSurface,
                                ),
                              ),
                              const SizedBox(height: 10),
                              Container(
                                padding: const EdgeInsets.all(16),
                                decoration: BoxDecoration(
                                  color: subtleBg,
                                  borderRadius: BorderRadius.circular(16),
                                  border: Border.all(color: borderColor),
                                ),
                                child: const Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    _TermsPoint(
                                      icon: Icons.shield_outlined,
                                      text:
                                          'Chỉ quét dấu hiệu lừa đảo trên tin nhắn và cuộc gọi nghi ngờ để cảnh báo theo thời gian thực.',
                                    ),
                                    SizedBox(height: 12),
                                    _TermsPoint(
                                      icon: Icons.lock_outline_rounded,
                                      text:
                                          'Tuân thủ nguyên tắc Zero-PII: không lưu trữ hay chia sẻ thông tin định danh cá nhân ngoài mục đích phát hiện gian lận.',
                                    ),
                                    SizedBox(height: 12),
                                    _TermsPoint(
                                      icon: Icons.tune_rounded,
                                      text:
                                          'Bạn có thể quản lý hoặc thu hồi quyền bất cứ lúc nào trong Cài đặt Android.',
                                    ),
                                  ],
                                ),
                              ),
                              const SizedBox(height: 24),
                              Text(
                                'Quyền bảo vệ bắt buộc',
                                style: theme.textTheme.titleMedium?.copyWith(
                                  fontWeight: FontWeight.w700,
                                  color: colors.onSurface,
                                ),
                              ),
                              const SizedBox(height: 10),
                              Container(
                                decoration: BoxDecoration(
                                  color: surfaceBg,
                                  borderRadius: BorderRadius.circular(16),
                                  border: Border.all(color: borderColor),
                                ),
                                child: Column(
                                  children: [
                                    _PermissionStatusRow(
                                      icon: Icons.notifications_outlined,
                                      title: 'Thông báo',
                                      description:
                                          'Hiển thị cảnh báo lừa đảo tức thì khi phát hiện rủi ro.',
                                      state: snapshot.notifications,
                                    ),
                                    Divider(
                                      height: 1,
                                      indent: 56,
                                      endIndent: 16,
                                      color: borderColor,
                                    ),
                                    _PermissionStatusRow(
                                      icon: Icons.sms_outlined,
                                      title: 'Tin nhắn SMS',
                                      description:
                                          'Nhận và kiểm tra tin nhắn lạ chứa đường dẫn hoặc nội dung giả mạo.',
                                      state: snapshot.sms,
                                    ),
                                  ],
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ),
                  Container(
                    decoration: BoxDecoration(
                      color: surfaceBg,
                      border: Border(top: BorderSide(color: borderColor)),
                    ),
                    child: SafeArea(
                      top: false,
                      child: Padding(
                        padding: const EdgeInsets.fromLTRB(20, 14, 20, 16),
                        child: Center(
                          child: ConstrainedBox(
                            constraints: const BoxConstraints(maxWidth: 540),
                            child: Column(
                              mainAxisSize: MainAxisSize.min,
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              children: [
                                if (_errorMessage != null) ...[
                                  Container(
                                    key: const Key(
                                      'terms_consent_error_notice',
                                    ),
                                    padding: const EdgeInsets.all(12),
                                    decoration: BoxDecoration(
                                      color: isDark
                                          ? const Color(0xFF3E181E)
                                          : AppTheme.errorSurface,
                                      borderRadius: BorderRadius.circular(12),
                                      border: Border.all(
                                        color: isDark
                                            ? const Color(0xFF6B2A30)
                                            : AppTheme.errorBorder,
                                      ),
                                    ),
                                    child: Row(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.start,
                                      children: [
                                        Icon(
                                          Icons.error_outline_rounded,
                                          size: 18,
                                          color: isDark
                                              ? const Color(0xFFFCA5A5)
                                              : AppTheme.error,
                                        ),
                                        const SizedBox(width: 10),
                                        Expanded(
                                          child: Text(
                                            _errorMessage!,
                                            style: TextStyle(
                                              fontSize: 13,
                                              height: 1.4,
                                              color: isDark
                                                  ? const Color(0xFFFECACA)
                                                  : AppTheme.error,
                                            ),
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                  const SizedBox(height: 12),
                                ],
                                InkWell(
                                  onTap: busy
                                      ? null
                                      : () =>
                                            _onCheckboxChanged(!_termsChecked),
                                  borderRadius: BorderRadius.circular(10),
                                  child: Padding(
                                    padding: const EdgeInsets.symmetric(
                                      vertical: 4,
                                    ),
                                    child: Row(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.start,
                                      children: [
                                        SizedBox(
                                          width: 24,
                                          height: 24,
                                          child: Checkbox(
                                            key: const Key(
                                              'terms_consent_checkbox',
                                            ),
                                            value: _termsChecked,
                                            onChanged: busy
                                                ? null
                                                : _onCheckboxChanged,
                                          ),
                                        ),
                                        const SizedBox(width: 10),
                                        Expanded(
                                          child: Text(
                                            'Tôi đã đọc và đồng ý với điều khoản sử dụng, chính sách bảo mật Zero-PII và cấp các quyền bảo vệ cần thiết.',
                                            style: TextStyle(
                                              fontSize: 13.5,
                                              height: 1.42,
                                              color: colors.onSurface,
                                            ),
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                ),
                                const SizedBox(height: 14),
                                FilledButton(
                                  key: const Key(
                                    'terms_consent_confirm_button',
                                  ),
                                  style: FilledButton.styleFrom(
                                    minimumSize: const Size.fromHeight(50),
                                    shape: RoundedRectangleBorder(
                                      borderRadius: BorderRadius.circular(14),
                                    ),
                                  ),
                                  onPressed: canConfirm
                                      ? _onConfirmPressed
                                      : null,
                                  child: busy
                                      ? const SizedBox(
                                          width: 20,
                                          height: 20,
                                          child: CircularProgressIndicator(
                                            strokeWidth: 2.2,
                                          ),
                                        )
                                      : const Text(
                                          'Xác nhận',
                                          style: TextStyle(
                                            fontSize: 15.5,
                                            fontWeight: FontWeight.w700,
                                          ),
                                        ),
                                ),
                              ],
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        );
      },
    );
  }
}

class _TermsPoint extends StatelessWidget {
  const _TermsPoint({required this.icon, required this.text});

  final IconData icon;
  final String text;

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final colors = Theme.of(context).colorScheme;
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.only(top: 2),
          child: Icon(
            icon,
            size: 18,
            color: isDark ? AppTheme.shieldBlue : AppTheme.blue,
          ),
        ),
        const SizedBox(width: 10),
        Expanded(
          child: Text(
            text,
            style: TextStyle(
              fontSize: 13.5,
              height: 1.45,
              color: colors.onSurface,
            ),
          ),
        ),
      ],
    );
  }
}

class _PermissionStatusRow extends StatelessWidget {
  const _PermissionStatusRow({
    required this.icon,
    required this.title,
    required this.description,
    required this.state,
  });

  final IconData icon;
  final String title;
  final String description;
  final AndroidPermissionState state;

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final colors = Theme.of(context).colorScheme;
    final granted = state.isGranted;

    final statusLabel = switch (state) {
      AndroidPermissionState.granted => 'Đã cấp',
      AndroidPermissionState.permanentlyDenied => 'Đã khóa trong Cài đặt',
      AndroidPermissionState.denied => 'Chưa cấp',
      AndroidPermissionState.unavailable => 'Không khả dụng',
    };

    final badgeBg = granted
        ? (isDark ? const Color(0xFF1D3352) : const Color(0xFFEAF3FF))
        : (isDark ? const Color(0xFF3E181E) : AppTheme.errorSurface);
    final badgeFg = granted
        ? (isDark ? const Color(0xFF9ACCFF) : AppTheme.navyMid)
        : (isDark ? const Color(0xFFFCA5A5) : AppTheme.error);

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 14),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            width: 34,
            height: 34,
            decoration: BoxDecoration(
              color: isDark ? const Color(0xFF1F2B42) : AppTheme.muted,
              borderRadius: BorderRadius.circular(10),
            ),
            child: Icon(
              icon,
              size: 19,
              color: isDark ? AppTheme.shieldBlue : AppTheme.navyMid,
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Wrap(
                  spacing: 8,
                  runSpacing: 6,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    Text(
                      title,
                      style: TextStyle(
                        fontSize: 15,
                        fontWeight: FontWeight.w700,
                        color: colors.onSurface,
                      ),
                    ),
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 9,
                        vertical: 3,
                      ),
                      decoration: BoxDecoration(
                        color: badgeBg,
                        borderRadius: BorderRadius.circular(999),
                      ),
                      child: Text(
                        statusLabel,
                        style: TextStyle(
                          fontSize: 11.5,
                          fontWeight: FontWeight.w700,
                          color: badgeFg,
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 4),
                Text(
                  description,
                  style: TextStyle(
                    fontSize: 13,
                    height: 1.4,
                    color: colors.onSurfaceVariant,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
