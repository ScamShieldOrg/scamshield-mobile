import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../app/auth_state.dart';
import '../auth/login_screen.dart';
import '../shared/guest_menu.dart';
import '../shared/scamshield_navigation.dart';
import 'home_intro.dart';
import 'scam_check_card.dart';
import 'scam_check_web_theme.dart';

class HomeScreen extends StatefulWidget {
  const HomeScreen({super.key, this.onSignOut, this.onLightModeChanged});

  final VoidCallback? onSignOut;
  final ValueChanged<bool>? onLightModeChanged;

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> {
  var _selectedTab = ScamShieldTab.check;

  void _openLogin(BuildContext context) {
    Navigator.of(
      context,
    ).push<bool>(MaterialPageRoute(builder: (_) => const LoginScreen()));
  }

  Future<void> _handleSignOut(BuildContext context, AuthState authState) async {
    await authState.signOut();
    if (!context.mounted) {
      return;
    }
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(const SnackBar(content: Text('Đã đăng xuất.')));
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final authState = context.watch<AuthState?>();
    final user = authState?.user;
    final VoidCallback? effectiveSignOut =
        widget.onSignOut ??
        (authState != null && authState.isAuthenticated
            ? () => _handleSignOut(context, authState)
            : null);

    return Scaffold(
      backgroundColor: ScamCheckWebTheme.canvasBg(isDark),
      endDrawer: GuestMenu(
        user: user,
        onLogin: () => _openLogin(context),
        onSignOut: effectiveSignOut,
        onLightModeChanged: widget.onLightModeChanged,
      ),
      body: SafeArea(
        bottom: false,
        child: ScamCheckCard(
          accessToken: authState?.session?.accessToken,
          deferQuotaLoad: authState?.isInitializing ?? false,
          onOpenLogin: () => _openLogin(context),
          onFollowUpTabChanged: (tab) => setState(() => _selectedTab = tab),
          idleHeader: const HomeIntro(),
        ),
      ),
      bottomNavigationBar: ScamShieldNavigation(
        selected: _selectedTab,
        onSignOut: effectiveSignOut,
        onLightModeChanged: widget.onLightModeChanged,
      ),
    );
  }
}
