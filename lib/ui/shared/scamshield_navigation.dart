import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../app/auth_state.dart';
import '../auth/login_screen.dart';
import '../auth/protected_session_guard.dart';
import '../call_analysis/call_analysis_screen.dart';
import '../report/report_screen.dart';
import '../sms_analysis/sms_analysis_channel.dart';
import '../sms_analysis/sms_analysis_screen.dart';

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

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final navigation = NavigationBar(
      selectedIndex: selected.index,
      onDestinationSelected: (index) async {
        final tab = ScamShieldTab.values[index];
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
        if (tab == selected &&
            (!requiresLogin || (token?.isNotEmpty ?? false))) {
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

        final reportToken = await authorizeScamShieldTab(context, tab);
        if (!context.mounted || reportToken == null) return;
        final smsGateway =
            context.read<SmsAnalysisGateway?>() ??
            const MethodChannelSmsAnalysisGateway();
        final route = MaterialPageRoute<void>(
          builder: (_) => switch (tab) {
            ScamShieldTab.smsAnalysis => SmsAnalysisScreen(
              accessToken: reportToken,
              gateway: smsGateway,
              onSignOut: onSignOut,
              onLightModeChanged: onLightModeChanged,
            ),
            ScamShieldTab.report => ReportScreen(
              accessToken: reportToken,
              onSignOut: onSignOut,
              onLightModeChanged: onLightModeChanged,
            ),
            ScamShieldTab.callAnalysis => CallAnalysisScreen(
              accessToken: reportToken,
              onSignOut: onSignOut,
              onLightModeChanged: onLightModeChanged,
            ),
            _ => CallAnalysisScreen(
              accessToken: reportToken,
              onSignOut: onSignOut,
              onLightModeChanged: onLightModeChanged,
            ),
          },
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
      },
      destinations: [
        const NavigationDestination(
          icon: Icon(Icons.note_add_outlined),
          label: 'Báo cáo',
        ),
        const NavigationDestination(
          icon: Icon(Icons.sms_outlined),
          selectedIcon: Icon(Icons.sms_rounded),
          label: 'Tin nhắn',
        ),
        NavigationDestination(
          icon: const Icon(Icons.policy_outlined),
          selectedIcon: DecoratedBox(
            decoration: BoxDecoration(
              color: colors.primary,
              borderRadius: BorderRadius.circular(18),
            ),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 5),
              child: Icon(Icons.policy_outlined, color: colors.onPrimary),
            ),
          ),
          label: 'Kiểm tra\nlừa đảo',
        ),
        const NavigationDestination(
          icon: Icon(Icons.phone_in_talk_outlined),
          selectedIcon: Icon(Icons.phone_in_talk_rounded),
          label: 'Cuộc gọi',
        ),
        const NavigationDestination(
          icon: Icon(Icons.menu_rounded),
          label: 'Menu',
        ),
      ],
    );
    return DefaultTextStyle.merge(
      textAlign: TextAlign.center,
      child: navigation,
    );
  }
}

Future<String?> authorizeScamShieldTab(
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
    if (proceed != true || !context.mounted) return null;
    final loggedIn = await Navigator.of(
      context,
    ).push<bool>(MaterialPageRoute(builder: (_) => const LoginScreen()));
    if (loggedIn != true || !context.mounted) return null;
  }
  return verifyProtectedSession(context);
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
