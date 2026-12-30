import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../app/auth_state.dart';
import '../../app/protection_sync_model.dart';
import 'protection_options.dart';
import '../../data/models/auth_user.dart';
import '../auth/profile_screen.dart';
import '../auth/login_screen.dart';
import '../auth/register_screen.dart';
import '../auth/protected_session_guard.dart';
import '../dispute/submit_dispute_screen.dart';
import '../education/education_screen.dart';
import '../my_reports/my_reports_screen.dart';
import '../resources/resource_screen.dart';
import 'empty_state_card.dart';
import 'scamshield_header.dart';
import 'scamshield_logo.dart';
import 'scamshield_navigation.dart';

enum _GuestDestination {
  history('Lịch sử kiểm tra', Icons.history),
  myReports('Báo cáo của tôi', Icons.folder_shared_outlined),
  myAppeals('Khiếu nại của tôi', Icons.gavel_outlined),
  rewards('Huy hiệu & Đổi thưởng', Icons.emoji_events_outlined);

  const _GuestDestination(this.title, this.icon);

  final String title;
  final IconData icon;
}

class GuestMenu extends StatelessWidget {
  const GuestMenu({
    super.key,
    this.user,
    this.onLogin,
    this.onSignOut,
    this.onLightModeChanged,
    this.isEducationOpen = false,
    this.isResourcesOpen = false,
    this.isMyReportsOpen = false,
    this.isDisputeOpen = false,
  });

  final AuthUser? user;
  final VoidCallback? onLogin;

  /// Supplied only while an authenticated session is active.
  final VoidCallback? onSignOut;
  final ValueChanged<bool>? onLightModeChanged;
  final bool isEducationOpen;
  final bool isResourcesOpen;
  final bool isMyReportsOpen;
  final bool isDisputeOpen;

  @override
  Widget build(BuildContext context) {
    final authState = context.watch<AuthState?>();
    final sync = context.watch<ProtectionSyncModel?>();
    final isSignedIn = authState != null
        ? authState.session != null
        : user != null || onSignOut != null;
    final colors = Theme.of(context).colorScheme;
    final themeMode = context.watch<ValueNotifier<ThemeMode>?>();
    final isLight = themeMode != null
        ? themeMode.value == ThemeMode.light
        : colors.brightness == Brightness.light;
    return Drawer(
      width: 292,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.horizontal(left: Radius.circular(24)),
      ),
      backgroundColor: colors.surface,
      surfaceTintColor: Colors.transparent,
      child: SafeArea(
        child: ListView(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 20),
          children: [
            DecoratedBox(
              decoration: BoxDecoration(
                gradient: const LinearGradient(
                  colors: [Color(0xFF0B132B), Color(0xFF194984)],
                ),
                borderRadius: BorderRadius.circular(18),
              ),
              child: ListTile(
                contentPadding: const EdgeInsets.fromLTRB(12, 8, 4, 8),
                leading: const ScamShieldLogo(size: 32),
                title: Text(
                  user?.displayName ?? 'ScamShield',
                  style: const TextStyle(
                    color: Colors.white,
                    fontWeight: FontWeight.w800,
                    fontSize: 17,
                  ),
                ),
                trailing: IconButton(
                  tooltip: 'Đóng menu',
                  color: Colors.white,
                  onPressed: () => Navigator.of(context).pop(),
                  icon: const Icon(Icons.close_rounded, size: 20),
                ),
              ),
            ),
            const SizedBox(height: 16),
            Card(
              margin: EdgeInsets.zero,
              elevation: 0,
              color: colors.surfaceContainerLow,
              clipBehavior: Clip.antiAlias,
              child: Column(
                children: [
                  ListTile(
                    leading: const _MenuIcon(icon: Icons.manage_search_rounded),
                    trailing: const Icon(Icons.chevron_right_rounded, size: 18),
                    title: const Text('Tra cứu tài nguyên'),
                    selected: isResourcesOpen,
                    onTap: () {
                      final navigator = Navigator.of(context);
                      navigator.pop();
                      if (isResourcesOpen) return;
                      final route = MaterialPageRoute<void>(
                        builder: (_) => ResourceScreen(
                          onSignOut: onSignOut,
                          onLightModeChanged: onLightModeChanged,
                        ),
                      );
                      if (isEducationOpen) {
                        navigator.pushReplacement(route);
                      } else {
                        navigator.push(route);
                      }
                    },
                  ),
                  ListTile(
                    leading: const _MenuIcon(icon: Icons.menu_book_outlined),
                    trailing: const Icon(Icons.chevron_right_rounded, size: 18),
                    title: const Text('Cẩm nang an toàn'),
                    selected: isEducationOpen,
                    onTap: () {
                      final navigator = Navigator.of(context);
                      navigator.pop();
                      if (isEducationOpen) return;
                      final route = MaterialPageRoute<void>(
                        builder: (_) => EducationScreen(
                          onSignOut: onSignOut,
                          onLightModeChanged: onLightModeChanged,
                        ),
                      );
                      if (isResourcesOpen) {
                        navigator.pushReplacement(route);
                      } else {
                        navigator.push(route);
                      }
                    },
                  ),
                  for (final destination in _GuestDestination.values)
                    if (isSignedIn || destination == _GuestDestination.history)
                      ListTile(
                        leading: _MenuIcon(icon: destination.icon),
                        trailing: const Icon(
                          Icons.chevron_right_rounded,
                          size: 18,
                        ),
                        title: Text(destination.title),
                        selected:
                            (destination == _GuestDestination.myReports &&
                                isMyReportsOpen) ||
                            (destination == _GuestDestination.myAppeals &&
                                isDisputeOpen),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(12),
                        ),
                        onTap: () async {
                          if (destination == _GuestDestination.myReports) {
                            final pageContext = Scaffold.of(context).context;
                            final navigator = Navigator.of(context);
                            navigator.pop();
                            if (isMyReportsOpen) return;
                            final token = await verifyProtectedSession(
                              pageContext,
                            );
                            if (!pageContext.mounted || token == null) return;
                            final route = MaterialPageRoute<void>(
                              builder: (_) => MyReportsScreen(
                                onSignOut: onSignOut,
                                onLightModeChanged: onLightModeChanged,
                              ),
                            );
                            if (isEducationOpen ||
                                isResourcesOpen ||
                                isDisputeOpen) {
                              navigator.pushReplacement(route);
                            } else {
                              navigator.push(route);
                            }
                            return;
                          }
                          if (destination == _GuestDestination.myAppeals) {
                            final pageContext = Scaffold.of(context).context;
                            final navigator = Navigator.of(context);
                            navigator.pop();
                            if (isDisputeOpen) return;
                            final token = await verifyProtectedSession(
                              pageContext,
                            );
                            if (!pageContext.mounted || token == null) return;
                            final route = MaterialPageRoute<void>(
                              builder: (_) => const SubmitDisputeScreen(),
                            );
                            if (isEducationOpen ||
                                isResourcesOpen ||
                                isMyReportsOpen) {
                              navigator.pushReplacement(route);
                            } else {
                              navigator.push(route);
                            }
                            return;
                          }
                          _openSection(context, destination.title, const [
                            (
                              'Tính năng đang được chuẩn bị',
                              'Mục này chưa khả dụng trên ứng dụng di động.',
                            ),
                          ]);
                        },
                      ),
                  if (isSignedIn &&
                      sync != null &&
                      sync.options != null &&
                      sync.owner != null)
                    ListTile(
                      leading: const _MenuIcon(icon: Icons.cloud_sync_outlined),
                      title: const Text('Đồng bộ dữ liệu'),
                      trailing: const Icon(
                        Icons.chevron_right_rounded,
                        size: 18,
                      ),
                      subtitle: Text(
                        sync.failed
                            ? 'Chưa đồng bộ được, sẽ tự thử lại'
                            : sync.busy
                            ? 'Đang đồng bộ…'
                            : sync.options!.length > 1
                            ? 'Đã bật'
                            : 'Đã tắt',
                      ),
                      onTap: () {
                        final navigator = Navigator.of(context);
                        navigator.pop();
                        showProtectionOptions(
                          navigator.overlay!.context,
                          sync,
                          sync.owner!,
                        );
                      },
                    ),
                  if (isSignedIn)
                    ListTile(
                      leading: const _MenuIcon(
                        icon: Icons.person_outline_rounded,
                      ),
                      trailing: const Icon(
                        Icons.chevron_right_rounded,
                        size: 18,
                      ),
                      title: const Text('Hồ sơ'),
                      onTap: () => _openAccountInfo(context),
                    ),
                ],
              ),
            ),
            const SizedBox(height: 12),
            Card(
              margin: EdgeInsets.zero,
              elevation: 0,
              color: colors.surfaceContainerLow,
              child: SwitchListTile(
                secondary: _MenuIcon(
                  icon: isLight
                      ? Icons.light_mode_outlined
                      : Icons.dark_mode_outlined,
                ),
                title: Align(
                  alignment: AlignmentDirectional.centerStart,
                  child: FittedBox(
                    fit: BoxFit.scaleDown,
                    child: Text(
                      isLight ? 'Chế độ sáng' : 'Chế độ tối',
                      maxLines: 1,
                      softWrap: false,
                    ),
                  ),
                ),
                value: isLight,
                onChanged: themeMode == null
                    ? onLightModeChanged
                    : (enabled) => themeMode.value = enabled
                          ? ThemeMode.light
                          : ThemeMode.dark,
              ),
            ),
            const SizedBox(height: 14),
            if (isSignedIn)
              OutlinedButton.icon(
                style: OutlinedButton.styleFrom(
                  foregroundColor: colors.error,
                  backgroundColor: colors.errorContainer.withValues(alpha: .22),
                  side: BorderSide(color: colors.error.withValues(alpha: .35)),
                  minimumSize: const Size.fromHeight(48),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(12),
                  ),
                ),
                icon: const Icon(Icons.logout_rounded, size: 20),
                label: Text(
                  authState?.isBusy == true ? 'Đang đăng xuất…' : 'Đăng xuất',
                ),
                onPressed:
                    authState?.isBusy == true ||
                        (authState == null && onSignOut == null)
                    ? null
                    : () => _confirmSignOut(context, authState),
              )
            else ...[
              FilledButton.icon(
                icon: const Icon(Icons.login, size: 18),
                label: const Text('Đăng nhập'),
                onPressed: () {
                  final navigator = Navigator.of(context);
                  final login = onLogin;
                  navigator.pop();
                  if (login == null) {
                    navigator.push<bool>(
                      MaterialPageRoute(builder: (_) => const LoginScreen()),
                    );
                  } else {
                    login();
                  }
                },
              ),
              const SizedBox(height: 6),
              OutlinedButton.icon(
                icon: const Icon(Icons.person_add_alt_outlined, size: 18),
                label: const Text('Tạo tài khoản miễn phí'),
                onPressed: () {
                  final navigator = Navigator.of(context);
                  navigator.pop();
                  navigator.push<bool>(
                    MaterialPageRoute(builder: (_) => const RegisterScreen()),
                  );
                },
              ),
            ],
          ],
        ),
      ),
    );
  }

  Future<void> _confirmSignOut(
    BuildContext context,
    AuthState? authState,
  ) async {
    final navigator = Navigator.of(context);
    final scaffold = Scaffold.of(context);
    final messenger = ScaffoldMessenger.of(context);
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) {
        final colors = Theme.of(dialogContext).colorScheme;
        return AlertDialog(
          scrollable: true,
          icon: Icon(Icons.logout_rounded, color: colors.error),
          title: const Text('Đăng xuất?'),
          content: const Text('Bạn có chắc muốn đăng xuất'),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialogContext, false),
              child: const Text('Hủy'),
            ),
            FilledButton(
              style: FilledButton.styleFrom(
                backgroundColor: colors.error,
                foregroundColor: colors.onError,
              ),
              onPressed: () => Navigator.pop(dialogContext, true),
              child: const Text('Đăng xuất'),
            ),
          ],
        );
      },
    );
    if (confirmed != true || !context.mounted || authState?.isBusy == true) {
      return;
    }

    try {
      if (authState != null) {
        await authState.signOut();
      } else {
        onSignOut?.call();
      }
    } catch (_) {
      if (messenger.mounted) {
        messenger.showSnackBar(
          const SnackBar(
            content: Text('Không xóa được phiên đăng nhập đã lưu.'),
          ),
        );
      }
    }
    if (!navigator.mounted) return;
    if (scaffold.mounted) {
      if (scaffold.isEndDrawerOpen) scaffold.closeEndDrawer();
      if (scaffold.isDrawerOpen) scaffold.closeDrawer();
    }
    navigator.pushAndRemoveUntil<bool>(
      MaterialPageRoute(builder: (_) => const LoginScreen()),
      (route) => route.isFirst,
    );
  }

  Future<void> _openAccountInfo(BuildContext context) async {
    final pageContext = Scaffold.of(context).context;
    final navigator = Navigator.of(context);
    final alreadyOpen = ModalRoute.of(pageContext)?.settings.name == '/account';
    navigator.pop();
    if (alreadyOpen) return;
    final token = await verifyProtectedSession(pageContext);
    if (!pageContext.mounted || token == null) return;

    navigator.push<void>(
      MaterialPageRoute(
        settings: const RouteSettings(name: '/account'),
        builder: (_) => ProfileScreen(
          onSignOut: onSignOut,
          onLightModeChanged: onLightModeChanged,
        ),
      ),
    );
  }

  void _openSection(
    BuildContext context,
    String title,
    List<(String, String)> cards,
  ) {
    final navigator = Navigator.of(context);
    navigator.pop();
    navigator.push<void>(
      MaterialPageRoute(
        builder: (_) => _SectionPage(
          title: title,
          cards: cards,
          onSignOut: onSignOut,
          onLightModeChanged: onLightModeChanged,
        ),
      ),
    );
  }
}

class _MenuIcon extends StatelessWidget {
  const _MenuIcon({required this.icon});

  final IconData icon;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Container(
      width: 36,
      height: 36,
      decoration: BoxDecoration(
        color: colors.secondaryContainer,
        borderRadius: BorderRadius.circular(10),
      ),
      child: Icon(icon, size: 19, color: colors.onSecondaryContainer),
    );
  }
}

class _SectionPage extends StatelessWidget {
  const _SectionPage({
    required this.title,
    required this.cards,
    this.onSignOut,
    this.onLightModeChanged,
  });

  final String title;
  final List<(String, String)> cards;
  final VoidCallback? onSignOut;
  final ValueChanged<bool>? onLightModeChanged;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      extendBody: true,
      appBar: ScamShieldHeader(pageTitle: title),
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
        top: false,
        child: ListView(
          padding: const EdgeInsets.fromLTRB(16, 16, 16, 100),
          children: [
            if (cards.isEmpty)
              EmptyStateCard(
                icon: Icons.construction_rounded,
                tone: EmptyStateTone.emerald,
                title: 'Tính năng đang được chuẩn bị',
                description: 'Mục này chưa khả dụng trên ứng dụng di động.',
                actionLabel: 'Quay lại',
                actionIcon: Icons.arrow_back_rounded,
                onAction: () => Navigator.of(context).maybePop(),
              )
            else
              for (final (heading, description) in cards)
                Padding(
                  padding: const EdgeInsets.only(bottom: 12),
                  child: EmptyStateCard(
                    icon: Icons.upcoming_outlined,
                    tone: EmptyStateTone.emerald,
                    title: heading,
                    description: description,
                    actionLabel: 'Quay lại',
                    actionIcon: Icons.arrow_back_rounded,
                    onAction: () => Navigator.of(context).maybePop(),
                  ),
                ),
          ],
        ),
      ),
    );
  }
}
