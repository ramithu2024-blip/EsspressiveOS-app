import 'dart:convert';
import 'dart:io';

/// Assumed v1 API; see README. Deliberately rejects HTTP and never handles credentials.
class DeviceApi {
  DeviceApi(Uri base)
    : base = base.replace(path: base.path.replaceFirst(RegExp(r'/$'), '')) {
    if (base.scheme != 'https') throw ArgumentError('HTTPS is required');
  }
  final Uri base;
  Future<Map<String, dynamic>> getDeviceInfo() =>
      _request('GET', '/api/v1/device');
  Future<Map<String, dynamic>> getSettings() =>
      _request('GET', '/api/v1/settings');
  Future<void> putSettings(Map<String, Object?> settings) async {
    await _request('PUT', '/api/v1/settings', settings);
  }

  Future<Map<String, dynamic>> _request(
    String method,
    String route, [
    Object? body,
  ]) async {
    final client = HttpClient()..connectionTimeout = const Duration(seconds: 8);
    try {
      final req = await client.openUrl(method, base.resolve(route));
      req.followRedirects = false;
      req.headers.contentType = ContentType.json;
      if (body != null) {
        req.write(jsonEncode(body));
      }
      final response = await req.close();
      final text = await response.transform(utf8.decoder).join();
      if (response.statusCode < 200 || response.statusCode >= 300) {
        throw HttpException('API returned ${response.statusCode}: $text');
      }
      return text.isEmpty
          ? <String, dynamic>{}
          : jsonDecode(text) as Map<String, dynamic>;
    } finally {
      client.close(force: true);
    }
  }
}
