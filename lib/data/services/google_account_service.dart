import 'package:flutter/services.dart';
import 'package:google_sign_in/google_sign_in.dart';

import '../../core/config/api_config.dart';
import '../models/api_exception.dart';

typedef GoogleAccount = ({String idToken, String email, String? name});

class GoogleAccountService {
  static final _signIn = GoogleSignIn(
    scopes: ['email'],
    serverClientId: ApiConfig.googleServerClientId,
  );

  static Future<GoogleAccount?> selectAccount() async {
    if (ApiConfig.googleServerClientId.trim().isEmpty) {
      throw const ApiException('Ứng dụng chưa được cấu hình xác thực Google.');
    }
    try {
      await _signIn.signOut();
      final account = await _signIn.signIn();
      if (account == null) return null;
      final token = (await account.authentication).idToken;
      if (token == null || token.isEmpty) {
        throw const ApiException('Không xác thực được tài khoản Google.');
      }
      return (idToken: token, email: account.email, name: account.displayName);
    } on MissingPluginException {
      throw const ApiException(
        'Bản cài đặt này chưa hỗ trợ đăng nhập Google. Hãy cài lại ứng dụng.',
      );
    } on PlatformException catch (error) {
      if (error.code == GoogleSignIn.kSignInCanceledError) return null;
      final nativeMessage = error.message ?? '';
      final configurationError =
          nativeMessage.contains('DEVELOPER_ERROR') ||
          RegExp(r'10:').hasMatch(nativeMessage);
      throw ApiException(switch (error.code) {
        GoogleSignIn.kNetworkError =>
          'Không kết nối được với Google. Hãy kiểm tra mạng và thử lại.',
        _ when configurationError =>
          'Cấu hình đăng nhập Google của bản cài đặt chưa hợp lệ. Vui lòng liên hệ hỗ trợ.',
        _ =>
          'Google không xác thực được tài khoản trên thiết bị này. Hãy thử lại hoặc chọn tài khoản khác.',
      });
    }
  }
}
