import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:scamshield_mobile/data/models/my_report_models.dart';
import 'package:scamshield_mobile/data/services/my_reports_api_service.dart';
import 'package:scamshield_mobile/data/services/report_service.dart';

void main() {
  const recordingId = 'ac164d5c-4280-42e2-a7f4-5e76a4d8cdcd';
  for (final (label, audio, image) in [
    ('chỉ ảnh', false, true),
    ('chỉ audio', true, false),
    ('audio và ảnh', true, true),
  ]) {
    test('multipart $label', () async {
      await http.runWithClient(
        () async {
          final report = await ReportService().submit(
            'token',
            {if (audio) 'audioRecordingId': recordingId},
            [
              if (image) (name: 'proof.png', bytes: Uint8List.fromList([1, 2])),
            ],
          );
          expect(report.id, 42);
        },
        () => MockClient.streaming((request, stream) async {
          expect(request.method, 'POST');
          expect(request.url.path, '/api/reports');
          final multipart = request as http.MultipartRequest;
          final parts = multipart.files.map((part) => part.field);
          expect(parts, image ? ['request', 'files'] : ['request']);
          final body = await stream.bytesToString();
          expect(body.contains('"audioRecordingId":"$recordingId"'), audio);
          return http.StreamedResponse(
            Stream.value(utf8.encode('{"success":true,"data":{"id":42}}')),
            200,
          );
        }),
      );
    });
  }

  test('báo cáo chỉ có audio và chưa có AI vẫn lấy được URL mới', () async {
    final detail = MyReportDetail.fromJson({
      'rawId': 42,
      'hasAudioEvidence': true,
    });
    expect(detail.hasAudioEvidence, isTrue);
    expect(detail.evidences, isEmpty);
    var playbackRequests = 0;
    final service = MyReportsApiService(
      baseUrl: 'https://api.test/api',
      client: MockClient((request) async {
        expect(request.url.path, '/api/user/reports/42/audio-evidence');
        return http.Response(
          jsonEncode({
            'success': true,
            'data': {
              'recordingId': recordingId,
              'durationSeconds': 27,
              if (request.url.queryParameters['playback'] == 'true')
                'playback': {
                  'playbackUrl': 'https://audio.test/${++playbackRequests}',
                },
            },
          }),
          200,
        );
      }),
    );
    addTearDown(service.close);
    final metadata = await service.fetchAudioEvidence('token', 42);
    expect(metadata['durationSeconds'], 27);
    expect(metadata['riskScore'], isNull);
    expect(playbackRequests, 0);
    final first = await service.fetchAudioEvidence('token', 42, playback: true);
    final second = await service.fetchAudioEvidence(
      'token',
      42,
      playback: true,
    );
    expect((first['playback'] as Map)['playbackUrl'], 'https://audio.test/1');
    expect((second['playback'] as Map)['playbackUrl'], 'https://audio.test/2');
  });
}
