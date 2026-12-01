import 'package:flutter/services.dart';

import '../../data/models/api_exception.dart';

Future<void> openMyReportEvidenceFile(String readUrl) async {
  const channel = MethodChannel('scamshield/evidence_file');
  try {
    if (await channel.invokeMethod<bool>('open', readUrl) == true) return;
  } on PlatformException {
    // Surface a localized error.
  } on MissingPluginException {
    // Surface a localized error.
  }
  throw const ApiException('Không thể mở tệp minh chứng.');
}
