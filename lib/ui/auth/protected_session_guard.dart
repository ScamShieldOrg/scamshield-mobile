import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../app/auth_state.dart';
import '../../data/models/api_exception.dart';
import 'session_expired_dialog.dart';

final _checkingNavigators = <NavigatorState>{};

Future<String?> verifyProtectedSession(BuildContext context) async {
  final navigator = Navigator.of(context);
  final route = ModalRoute.of(context);
  final auth = context.read<AuthState?>();
  final token = auth?.session?.accessToken;
  if (auth == null ||
      token == null ||
      token.isEmpty ||
      !_checkingNavigators.add(navigator)) {
    return null;
  }
  try {
    final verified = await auth.verifySession(token);
    return context.mounted &&
            route?.isCurrent != false &&
            auth.session?.accessToken == verified
        ? verified
        : null;
  } on ApiException catch (error) {
    if (!context.mounted || route?.isCurrent == false) return null;
    if (error.statusCode == 401) {
      final loggedIn = await showSessionExpiredDialog(
        context,
        expiredToken: auth.ownsAccessToken(token)
            ? auth.session!.accessToken
            : token,
      );
      return context.mounted && route?.isCurrent != false && loggedIn
          ? auth.session?.accessToken
          : null;
    }
    _showVerificationError(context);
    return null;
  } on Exception {
    if (context.mounted && route?.isCurrent != false) {
      _showVerificationError(context);
    }
    return null;
  } finally {
    _checkingNavigators.remove(navigator);
  }
}

void _showVerificationError(BuildContext context) {
  ScaffoldMessenger.of(context).showSnackBar(
    const SnackBar(
      content: Text('Chưa thể kiểm tra phiên đăng nhập. Vui lòng thử lại.'),
    ),
  );
}
