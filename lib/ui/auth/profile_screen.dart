import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../app/auth_state.dart';
import '../../core/theme/app_theme.dart';
import '../shared/guest_menu.dart';
import '../shared/scamshield_header.dart';
import '../shared/scamshield_navigation.dart';
import 'login_screen.dart';

class ProfileScreen extends StatelessWidget {
  const ProfileScreen({super.key, this.onSignOut, this.onLightModeChanged});

  final VoidCallback? onSignOut;
  final ValueChanged<bool>? onLightModeChanged;

  @override
  Widget build(BuildContext context) {
    final user = context.select((AuthState state) => state.user);
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final phone = user?.phoneNumber?.trim() ?? '';
    final verified = phone.isNotEmpty && user?.isPhoneVerified == true;

    return Scaffold(
      appBar: const ScamShieldHeader(),
      endDrawer: GuestMenu(
        onSignOut: onSignOut,
        onLightModeChanged: onLightModeChanged,
      ),
      bottomNavigationBar: ScamShieldNavigation(
        selected: ScamShieldTab.menu,
        onSignOut: onSignOut,
        onLightModeChanged: onLightModeChanged,
      ),
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.all(16),
          children: [
            Text(
              'Hồ sơ',
              style: theme.textTheme.headlineSmall?.copyWith(
                fontWeight: FontWeight.w800,
              ),
            ),
            const SizedBox(height: 16),
            if (user == null) ...[
              const Text('Đăng nhập để xem thông tin tài khoản.'),
              const SizedBox(height: 12),
              FilledButton(
                onPressed: () => Navigator.of(context).push<bool>(
                  MaterialPageRoute(builder: (_) => const LoginScreen()),
                ),
                child: const Text('Đăng nhập'),
              ),
            ] else
              DecoratedBox(
                decoration: BoxDecoration(
                  color: colors.surface,
                  borderRadius: BorderRadius.circular(16),
                  border: Border.all(color: colors.outlineVariant),
                ),
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 16),
                  child: Column(
                    children: [
                      _AccountDetail(
                        icon: Icons.person_outline_rounded,
                        label: 'Họ và tên',
                        value: user.fullName,
                      ),
                      const Divider(height: 1),
                      _AccountDetail(
                        icon: Icons.email_outlined,
                        label: 'Email',
                        value: user.email,
                      ),
                      const Divider(height: 1),
                      _AccountDetail(
                        icon: Icons.phone_outlined,
                        label: 'Số điện thoại',
                        value: _formatPhone(phone),
                        status: phone.isEmpty
                            ? null
                            : verified
                            ? 'Đã xác thực'
                            : 'Chưa xác thực',
                        verified: verified,
                      ),
                    ],
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

String _formatPhone(String phone) {
  return phone.replaceFirstMapped(
    RegExp(r'^(0[0-9]{3}|\+84[0-9]{3})([0-9]{3})([0-9]{3})$'),
    (match) => '${match[1]} ${match[2]} ${match[3]}',
  );
}

class _AccountDetail extends StatelessWidget {
  const _AccountDetail({
    required this.icon,
    required this.label,
    required this.value,
    this.status,
    this.verified = false,
  });

  final IconData icon;
  final String label;
  final String? value;
  final String? status;
  final bool verified;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final text = value?.trim() ?? '';
    final badgeColor = verified ? Colors.white : colors.onSurfaceVariant;

    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 16),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          ExcludeSemantics(
            child: CircleAvatar(
              radius: 20,
              backgroundColor: colors.secondaryContainer,
              foregroundColor: colors.onSecondaryContainer,
              child: Icon(icon, size: 20),
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  label,
                  style: theme.textTheme.labelMedium?.copyWith(
                    color: colors.onSurfaceVariant,
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  text.isEmpty ? 'Chưa cập nhật' : text,
                  style: theme.textTheme.titleMedium,
                ),
                if (status case final label?) ...[
                  const SizedBox(height: 8),
                  DecoratedBox(
                    decoration: BoxDecoration(
                      color: verified
                          ? AppTheme.verifiedBadgeBackground
                          : colors.surfaceContainerHighest,
                      borderRadius: BorderRadius.circular(16),
                    ),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 10,
                        vertical: 5,
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          if (verified) ...[
                            ExcludeSemantics(
                              child: Icon(
                                Icons.verified_outlined,
                                size: 16,
                                color: badgeColor,
                              ),
                            ),
                            const SizedBox(width: 6),
                          ],
                          Flexible(
                            child: Text(
                              label,
                              style: theme.textTheme.labelMedium?.copyWith(
                                color: badgeColor,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }
}
