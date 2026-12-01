import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../app/auth_state.dart';
import 'login_screen.dart';

Future<bool> showSessionExpiredDialog(
  BuildContext context, {
  required String expiredToken,
  bool leaveOnCancel = false,
}) async {
  final auth = context.read<AuthState?>();
  if (auth == null) return false;
  if (auth.session?.accessToken != expiredToken) return auth.isAuthenticated;

  final route = ModalRoute.of(context);
  final signIn = await showDialog<bool>(
    context: context,
    builder: (dialogContext) => AlertDialog(
      title: const Text('Phiên đăng nhập đã hết hạn'),
      content: const Text('Vui lòng đăng nhập lại để tiếp tục.'),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(dialogContext).pop(false),
          child: const Text('Hủy'),
        ),
        FilledButton(
          onPressed: () => Navigator.of(dialogContext).pop(true),
          child: const Text('Đăng nhập'),
        ),
      ],
    ),
  );
  if (!context.mounted) return false;
  if (signIn != true) {
    if (leaveOnCancel && route?.isCurrent == true) {
      await Navigator.of(context).maybePop();
    }
    return false;
  }
  if (auth.session?.accessToken != expiredToken) return auth.isAuthenticated;
  final loggedIn = await Navigator.of(
    context,
  ).push<bool>(MaterialPageRoute(builder: (_) => const LoginScreen()));
  if (loggedIn == true && auth.isAuthenticated) return true;
  if (context.mounted && leaveOnCancel && route?.isCurrent == true) {
    await Navigator.of(context).maybePop();
  }
  return false;
}
