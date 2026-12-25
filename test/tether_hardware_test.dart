import 'dart:io';

import 'package:espos_tether/src/tether_transport.dart';
import 'package:flutter_test/flutter_test.dart';

final _usbPort = Platform.environment['ESPOS_TETHER_USB_PORT'] ?? '';
final _wifiHost = Platform.environment['ESPOS_TETHER_WIFI_HOST'] ?? '';
final _otaManifest = Platform.environment['ESPOS_TETHER_OTA_MANIFEST'] ?? '';
final _adminPassword =
    Platform.environment['ESPOS_TETHER_ADMIN_PASSWORD'] ?? '';

Future<(TetherDeviceIdentity, String)> _pairOverUsb() async {
  final connection = await TetherUsbConnection.open(_usbPort);
  try {
    final identity = await connection.identify();
    final token = await connection.readPairingToken();
    await connection.authenticate(identity.deviceId, token);
    return (identity, token);
  } finally {
    await connection.close();
  }
}

void main() {
  test(
    'physical USB pairing and authenticated diagnostics',
    () async {
      final connection = await TetherUsbConnection.open(_usbPort);
      try {
        final identity = await connection.identify();
        final token = await connection.readPairingToken();
        await connection.authenticate(identity.deviceId, token);
        final status = await connection.command('status');
        expect(status, contains('Tether:'));
        expect(status, contains('largest block:'));
      } finally {
        await connection.close();
      }
    },
    skip: _usbPort.isEmpty
        ? 'Set ESPOS_TETHER_USB_PORT for hardware tests'
        : null,
    timeout: const Timeout(Duration(seconds: 30)),
  );

  test(
    'physical USB runtime registry exposes settings needed for safe backup',
    () async {
      final connection = await TetherUsbConnection.open(_usbPort);
      try {
        final identity = await connection.identify();
        final token = await connection.readPairingToken();
        await connection.authenticate(identity.deviceId, token);
        final registry = await connection.command('config list');
        expect(registry, contains('OK\tlist'));
        expect(registry, contains('clock.format\tenum\twritable'));
        expect(registry, contains('wifi.password\tsecret\twritable,sensitive'));
        final value = await connection.command('config get clock.format');
        expect(value, matches(RegExp(r'OK\tget\tclock\.format\t(12h|24h)')));
      } finally {
        await connection.close();
      }
    },
    skip: _usbPort.isEmpty
        ? 'Set ESPOS_TETHER_USB_PORT for hardware tests'
        : null,
    timeout: const Timeout(Duration(seconds: 30)),
  );

  test(
    'physical pinned WSS pairing and authenticated diagnostics',
    () async {
      final (identity, token) = await _pairOverUsb();
      final connection = await TetherWebSocketConnection.connect(
        host: _wifiHost,
        deviceId: identity.deviceId,
        expectedFingerprint: identity.fingerprint,
        pairingToken: token,
      );
      try {
        final status = await connection.command('status');
        expect(status, contains('Wi-Fi: connected'));
      } finally {
        await connection.close();
      }
    },
    skip: _usbPort.isEmpty || _wifiHost.isEmpty
        ? 'Set ESPOS_TETHER_USB_PORT and ESPOS_TETHER_WIFI_HOST for hardware tests'
        : null,
    timeout: const Timeout(Duration(seconds: 45)),
  );

  test(
    'physical authenticated WSS OTA reports progress and boots the image',
    () async {
      final (identity, token) = await _pairOverUsb();
      final progress = <(int, int)>[];
      final connection = await TetherWebSocketConnection.connect(
        host: _wifiHost,
        deviceId: identity.deviceId,
        expectedFingerprint: identity.fingerprint,
        pairingToken: token,
        onProgress: (received, total) => progress.add((received, total)),
      );
      try {
        expect(
          await connection.command(
            'auth --prompt',
            onPrompt: (_) async => _adminPassword,
          ),
          contains('Authorized'),
        );
        final result = await connection.command('ota $_otaManifest');
        expect(result, contains('Signed image verified and staged'));
        expect(progress, isNotEmpty);
      } finally {
        await connection.close();
      }
    },
    skip:
        _usbPort.isEmpty ||
            _wifiHost.isEmpty ||
            _otaManifest.isEmpty ||
            _adminPassword.isEmpty
        ? 'Set USB, Wi-Fi, OTA manifest and admin-password test variables'
        : null,
    timeout: const Timeout(Duration(minutes: 2)),
  );
}
