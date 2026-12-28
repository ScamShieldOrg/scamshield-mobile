import 'dart:convert';

import 'package:geolocator/geolocator.dart';
import 'package:http/http.dart' as http;

Future<String?> locateReportProvince() async {
  if (!await Geolocator.isLocationServiceEnabled()) return null;
  var permission = await Geolocator.checkPermission();
  if (permission == LocationPermission.denied) {
    permission = await Geolocator.requestPermission();
  }
  if (permission != LocationPermission.whileInUse &&
      permission != LocationPermission.always) {
    return null;
  }
  final position = await Geolocator.getCurrentPosition(
    locationSettings: const LocationSettings(
      accuracy: LocationAccuracy.low,
      timeLimit: Duration(seconds: 15),
    ),
  );
  final response = await http
      .get(
        Uri.https('api.bigdatacloud.net', '/data/reverse-geocode-client', {
          'latitude': position.latitude.toStringAsFixed(3),
          'longitude': position.longitude.toStringAsFixed(3),
          'localityLanguage': 'vi',
        }),
      )
      .timeout(const Duration(seconds: 8));
  if (response.statusCode != 200) return null;
  final data = jsonDecode(utf8.decode(response.bodyBytes));
  if (data is! Map || data['countryCode'] != 'VN') return null;
  final province = data['principalSubdivision'];
  return province is String && province.trim().isNotEmpty ? province : null;
}
