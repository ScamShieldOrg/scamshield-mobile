import 'dart:ui' as ui;

import 'package:flutter/painting.dart';

import '../../data/services/report_service.dart';
import 'call_analysis_models.dart';

Future<ReportEvidence?> buildCallAnalysisReportEvidence(
  AnalyzedCallItem record,
) async {
  if (record.status != CallAnalysisStatus.completed ||
      (record.verdict == CallVerdict.none &&
          record.summary.trim().isEmpty &&
          record.evidence.isEmpty)) {
    return null;
  }

  final verdict = switch (record.verdict) {
    CallVerdict.scamRisk => 'Nguy cơ lừa đảo',
    CallVerdict.lowRisk => 'Rủi ro thấp',
    CallVerdict.unknown || CallVerdict.none => 'Chưa đủ căn cứ',
  };
  const width = 840;
  const padding = 32.0;
  final painter = TextPainter(
    textDirection: TextDirection.ltr,
    maxLines: 48,
    ellipsis: '…',
    text: TextSpan(
      style: const TextStyle(
        color: Color(0xFF172335),
        fontSize: 25,
        height: 1.4,
      ),
      children: [
        const TextSpan(
          text: 'Kết quả phân tích AI\n\n',
          style: TextStyle(fontSize: 34, fontWeight: FontWeight.bold),
        ),
        TextSpan(text: 'Số điện thoại: ${record.formattedPhoneNumber}\n'),
        TextSpan(text: 'Đánh giá: $verdict\n'),
        if (record.verdict != CallVerdict.none && record.riskScore.isFinite)
          TextSpan(text: 'Điểm rủi ro: ${record.riskScore.round()}%\n'),
        if (record.scamType.trim().isNotEmpty)
          TextSpan(text: 'Loại lừa đảo: ${record.scamType.trim()}\n'),
        if (record.summary.trim().isNotEmpty)
          TextSpan(text: '\n${record.summary.trim()}\n'),
        for (final signal in record.evidence) TextSpan(text: '\n– $signal'),
      ],
    ),
  );
  try {
    painter.layout(maxWidth: width - 2 * padding);
    final height = (painter.height + 2 * padding).ceil();
    final recorder = ui.PictureRecorder();
    final canvas = Canvas(recorder);
    canvas.drawColor(const Color(0xFFFFFFFF), BlendMode.src);
    painter.paint(canvas, const Offset(padding, padding));
    final picture = recorder.endRecording();
    try {
      final image = await picture.toImage(width, height);
      try {
        final data = await image.toByteData(format: ui.ImageByteFormat.png);
        if (data == null) {
          throw const FormatException('Không tạo được ảnh phân tích AI.');
        }
        return (
          name: 'ket-qua-phan-tich-ai.png',
          bytes: data.buffer.asUint8List(
            data.offsetInBytes,
            data.lengthInBytes,
          ),
        );
      } finally {
        image.dispose();
      }
    } finally {
      picture.dispose();
    }
  } finally {
    painter.dispose();
  }
}
