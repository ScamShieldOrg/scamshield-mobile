import 'dart:ui';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import '../../app/auth_state.dart';
import '../auth/login_screen.dart';
import '../auth/protected_session_guard.dart';
import '../call_analysis/call_analysis_screen.dart';
import '../report/report_screen.dart';
import '../sms_analysis/sms_analysis_channel.dart';
import '../sms_analysis/sms_analysis_screen.dart';
import 'guest_menu.dart';
import 'scamshield_header.dart';
import 'tab_skeleton.dart';

enum ScamShieldTab { report, smsAnalysis, check, callAnalysis, menu }

class ScamShieldNavigation extends StatelessWidget {
  const ScamShieldNavigation({
    super.key,
    required this.selected,
    this.onSignOut,
    this.onLightModeChanged,
    this.confirmTabChange,
  });

  final ScamShieldTab selected;
  final VoidCallback? onSignOut;
  final ValueChanged<bool>? onLightModeChanged;
  final Future<bool> Function()? confirmTabChange;

  Future<void> _onTabSelected(BuildContext context, ScamShieldTab tab) async {
    HapticFeedback.selectionClick();
    if (tab == ScamShieldTab.menu) {
      final scaffold = Scaffold.of(context);
      if (scaffold.hasEndDrawer) {
        scaffold.openEndDrawer();
      } else {
        scaffold.openDrawer();
      }
      return;
    }
    final navigator = Navigator.of(context);
    final token = context.read<AuthState?>()?.session?.accessToken;
    final requiresLogin = tab != ScamShieldTab.check;
    if (tab == selected && (!requiresLogin || (token?.isNotEmpty ?? false))) {
      return;
    }

    final confirm = confirmTabChange;
    if (tab != selected &&
        confirm != null &&
        (!await confirm() || !context.mounted)) {
      return;
    }

    if (tab == ScamShieldTab.check) {
      navigator.popUntil((route) => route.isFirst);
      return;
    }

    if (!await _ensureSignedIn(context, tab) || !context.mounted) return;
    final route = MaterialPageRoute<void>(
      builder: (_) => _ProtectedTab(
        tab: tab,
        onSignOut: onSignOut,
        onLightModeChanged: onLightModeChanged,
      ),
    );
    if (tab == ScamShieldTab.report) {
      navigator.push(route);
    } else if (selected == ScamShieldTab.check ||
        selected == ScamShieldTab.menu) {
      navigator.popUntil((route) => route.isFirst);
      navigator.push(route);
    } else {
      navigator.pushReplacement(route);
    }
  }

  static const _destinations = [
    (
      tab: ScamShieldTab.report,
      label: 'Báo cáo',
      icon: Icons.note_add_outlined,
      selectedIcon: Icons.note_add_rounded,
    ),
    (
      tab: ScamShieldTab.smsAnalysis,
      label: 'Tin nhắn',
      icon: Icons.sms_outlined,
      selectedIcon: Icons.sms_rounded,
    ),
    (
      tab: ScamShieldTab.check,
      label: 'Kiểm tra',
      icon: Icons.policy_outlined,
      selectedIcon: Icons.policy_rounded,
    ),
    (
      tab: ScamShieldTab.callAnalysis,
      label: 'Cuộc gọi',
      icon: Icons.phone_in_talk_outlined,
      selectedIcon: Icons.phone_in_talk_rounded,
    ),
    (
      tab: ScamShieldTab.menu,
      label: 'Menu',
      icon: Icons.apps_rounded,
      selectedIcon: Icons.apps_rounded,
    ),
  ];

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final accent = isDark ? const Color(0xFF34D399) : const Color(0xFF059669);
    final inactiveColor = isDark
        ? const Color(0xFF94A3B8)
        : const Color(0xFF334155);

    return SafeArea(
      top: false,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(14, 4, 14, 10),
        child: Center(
          heightFactor: 1,
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 460),
            child: DecoratedBox(
              key: const Key('scamshield_liquid_glass_nav'),
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(32),
                border: Border.all(
                  color: isDark
                      ? const Color(0x2EFFFFFF)
                      : const Color(0x180F172A),
                  width: 0.8,
                ),
                boxShadow: isDark
                    ? const [
                        BoxShadow(
                          color: Color(0x66000000),
                          blurRadius: 26,
                          offset: Offset(0, 10),
                        ),
                      ]
                    : const [
                        BoxShadow(
                          color: Color(0x180F172A),
                          blurRadius: 24,
                          spreadRadius: -2,
                          offset: Offset(0, 10),
                        ),
                        BoxShadow(
                          color: Color(0x0A0F172A),
                          blurRadius: 6,
                          offset: Offset(0, 2),
                        ),
                      ],
              ),
              child: ClipRRect(
                borderRadius: BorderRadius.circular(32),
                child: BackdropFilter(
                  filter: ImageFilter.blur(sigmaX: 22, sigmaY: 22),
                  child: Container(
                    height: 64,
                    padding: const EdgeInsets.symmetric(
                      horizontal: 6,
                      vertical: 5,
                    ),
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(32),
                      gradient: LinearGradient(
                        begin: Alignment.topCenter,
                        end: Alignment.bottomCenter,
                        colors: isDark
                            ? const [Color(0xD4162236), Color(0xC20B1320)]
                            : const [Color(0xE0FFFFFF), Color(0xC4F1F5F9)],
                      ),
                      border: Border.all(
                        color: isDark
                            ? const Color(0x26FFFFFF)
                            : const Color(0xE6FFFFFF),
                        width: 1.1,
                      ),
                    ),
                    child: Row(
                      children: [
                        for (final dest in _destinations)
                          Expanded(
                            child: _LiquidGlassNavItem(
                              label: dest.label,
                              icon: dest.icon,
                              selectedIcon: dest.selectedIcon,
                              isSelected: dest.tab == selected,
                              isDark: isDark,
                              accent: accent,
                              inactiveColor: inactiveColor,
                              onTap: () => _onTabSelected(context, dest.tab),
                            ),
                          ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _LiquidGlassNavItem extends StatelessWidget {
  const _LiquidGlassNavItem({
    required this.label,
    required this.icon,
    required this.selectedIcon,
    required this.isSelected,
    required this.isDark,
    required this.accent,
    required this.inactiveColor,
    required this.onTap,
  });

  final String label;
  final IconData icon;
  final IconData selectedIcon;
  final bool isSelected;
  final bool isDark;
  final Color accent;
  final Color inactiveColor;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final fg = isSelected ? accent : inactiveColor;
    final reduceMotion = MediaQuery.disableAnimationsOf(context);
    return Semantics(
      button: true,
      selected: isSelected,
      label: label,
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(24),
          splashColor: accent.withValues(alpha: 0.12),
          highlightColor: accent.withValues(alpha: 0.08),
          child: AnimatedContainer(
            duration: reduceMotion
                ? Duration.zero
                : const Duration(milliseconds: 200),
            curve: Curves.easeOutCubic,
            padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 5),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(24),
              gradient: isSelected
                  ? LinearGradient(
                      begin: Alignment.topCenter,
                      end: Alignment.bottomCenter,
                      colors: isDark
                          ? const [Color(0x3334D399), Color(0x1A10B981)]
                          : const [Color(0x2610B981), Color(0x12059669)],
                    )
                  : null,
              border: isSelected
                  ? Border.all(
                      color: isDark
                          ? const Color(0x4D34D399)
                          : const Color(0x38059669),
                      width: 0.9,
                    )
                  : Border.all(color: Colors.transparent, width: 0.9),
            ),
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Icon(isSelected ? selectedIcon : icon, size: 21, color: fg),
                const SizedBox(height: 2),
                Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    fontSize: 11,
                    height: 1.15,
                    letterSpacing: -0.1,
                    fontWeight: isSelected ? FontWeight.w700 : FontWeight.w500,
                    color: fg,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

Future<String?> authorizeScamShieldTab(
  BuildContext context,
  ScamShieldTab tab, {
  String? loginPromptMessage,
}) async {
  if (!await _ensureSignedIn(
        context,
        tab,
        loginPromptMessage: loginPromptMessage,
      ) ||
      !context.mounted) {
    return null;
  }
  return verifyProtectedSession(context);
}

Future<bool> _ensureSignedIn(
  BuildContext context,
  ScamShieldTab tab, {
  String? loginPromptMessage,
}) async {
  final token = context.read<AuthState?>()?.session?.accessToken;
  if (token == null || token.isEmpty) {
    final message =
        loginPromptMessage ??
        switch (tab) {
          ScamShieldTab.report => 'Vui lòng đăng nhập để gửi báo cáo.',
          ScamShieldTab.smsAnalysis =>
            'Vui lòng đăng nhập để sử dụng phân tích SMS lừa đảo.',
          ScamShieldTab.callAnalysis =>
            'Vui lòng đăng nhập để sử dụng Phân tích cuộc gọi lừa đảo.',
          _ => 'Vui lòng đăng nhập để tiếp tục.',
        };
    final proceed = await _showLoginPrompt(context, message);
    if (proceed != true || !context.mounted) return false;
    final loggedIn = await Navigator.of(
      context,
    ).push<bool>(MaterialPageRoute(builder: (_) => const LoginScreen()));
    if (loggedIn != true || !context.mounted) return false;
  }
  return true;
}

Future<bool?> _showLoginPrompt(BuildContext context, String message) =>
    showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        scrollable: true,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(24)),
        icon: Center(
          child: CircleAvatar(
            radius: 26,
            backgroundColor: Theme.of(context).colorScheme.secondaryContainer,
            foregroundColor: Theme.of(context).colorScheme.onSecondaryContainer,
            child: const Icon(Icons.verified_user_outlined),
          ),
        ),
        title: const Text(
          'Cần đăng nhập',
          textAlign: TextAlign.center,
          style: TextStyle(fontSize: 21, fontWeight: FontWeight.w800),
        ),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              message,
              textAlign: TextAlign.center,
              style: TextStyle(
                color: Theme.of(context).colorScheme.onSurfaceVariant,
              ),
            ),
            const SizedBox(height: 20),
            FilledButton.icon(
              onPressed: () => Navigator.pop(context, true),
              icon: const Icon(Icons.login_rounded, size: 18),
              label: const Text(
                'Đến trang đăng nhập',
                textAlign: TextAlign.center,
              ),
            ),
            const SizedBox(height: 4),
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('Hủy'),
            ),
          ],
        ),
      ),
    );

class _ProtectedTab extends StatefulWidget {
  const _ProtectedTab({
    required this.tab,
    this.onSignOut,
    this.onLightModeChanged,
  });
  final ScamShieldTab tab;
  final VoidCallback? onSignOut;
  final ValueChanged<bool>? onLightModeChanged;

  @override
  State<_ProtectedTab> createState() => _ProtectedTabState();
}

class _ProtectedTabState extends State<_ProtectedTab> {
  String? _token;
  bool _checking = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // A covered route may need to resume verification when it becomes visible.
    if (ModalRoute.isCurrentOf(context) == true &&
        _token == null &&
        !_checking) {
      _checking = true;
      WidgetsBinding.instance.addPostFrameCallback((_) async {
        if (!mounted) return;
        final token = await verifyProtectedSession(context);
        _checking = false;
        if (!mounted || ModalRoute.of(context)?.isCurrent != true) return;
        if (token == null) {
          Navigator.of(context).pop();
          return;
        }
        setState(() => _token = token);
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final token = _token;
    final signOut = widget.onSignOut;
    final changeMode = widget.onLightModeChanged;
    if (token == null) {
      final report = widget.tab == ScamShieldTab.report;
      return Scaffold(
        appBar: report ? const ScamShieldHeader() : null,
        endDrawer: GuestMenu(
          onSignOut: signOut,
          onLightModeChanged: changeMode,
        ),
        bottomNavigationBar: ScamShieldNavigation(
          selected: widget.tab,
          onSignOut: signOut,
          onLightModeChanged: changeMode,
        ),
        body: SafeArea(
          child: TabSkeleton(report: report, showHeader: !report),
        ),
      );
    }
    return switch (widget.tab) {
      ScamShieldTab.smsAnalysis => SmsAnalysisScreen(
        accessToken: token,
        gateway:
            context.read<SmsAnalysisGateway?>() ??
            const MethodChannelSmsAnalysisGateway(),
        onSignOut: signOut,
        onLightModeChanged: changeMode,
      ),
      ScamShieldTab.report => ReportScreen(
        accessToken: token,
        onSignOut: signOut,
        onLightModeChanged: changeMode,
      ),
      ScamShieldTab.callAnalysis => CallAnalysisScreen(
        accessToken: token,
        onSignOut: signOut,
        onLightModeChanged: changeMode,
      ),
      _ => throw StateError('Unexpected protected tab'),
    };
  }
}
