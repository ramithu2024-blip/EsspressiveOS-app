import 'dart:io';

import 'package:espos_tether/src/tether_transport.dart';
import 'package:flutter_test/flutter_test.dart';

final _usbPort = Platform.environment['ESPOS_TETHER_USB_PORT'] ?? '';
final _wifiHost = Platform.environment['ESPOS_TETHER_WIFI_HOST'] ?? '';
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

Future<TetherUsbConnection> _openPairedUsb(
  TetherDeviceIdentity identity,
  String token,
) async {
  final connection = await TetherUsbConnection.open(_usbPort);
  try {
    await connection.authenticate(identity.deviceId, token);
    return connection;
  } catch (_) {
    await connection.close();
    rethrow;
  }
}

Future<String> _getClockFormat(TetherUsbConnection connection) async {
  return _parseClockFormat(await connection.command('config get clock.format'));
}

Future<String> _getClockFormatWss(TetherWebSocketConnection connection) async {
  return _parseClockFormat(await connection.command('config get clock.format'));
}

String _parseClockFormat(String output) {
  final match = RegExp(r'(?:^|\n)OK\tget\tclock\.format\t(12h|24h)(?:\n|$)')
      .firstMatch(output);
  if (match == null) {
    throw StateError('Unexpected clock.format response: $output');
  }
  return match.group(1)!;
}

Future<void> _setClockFormatWss(
  TetherWebSocketConnection connection,
  String value,
) async {
  final output = await connection.command('config set clock.format $value');
  expect(output, contains('OK'));
}

Future<void> _setClockFormat(
  TetherUsbConnection connection,
  String value,
) async {
  final output = await connection.command('config set clock.format $value');
  expect(output, contains('OK'));
}

Future<void> _persistClockFormat(
  TetherUsbConnection connection,
  String value,
) async {
  final output = await connection.command(
    'config set clock.format $value --persist',
  );
  expect(output, contains('OK'));
}

Future<void> _persistClockFormatWss(
  TetherWebSocketConnection connection,
  String value,
) async {
  final output = await connection.command(
    'config set clock.format $value --persist',
  );
  expect(output, contains('OK'));
}

String _durableClockFormat(String diff, String runtimeValue) {
  for (final line in diff.split('\n')) {
    if (!line.startsWith('clock.format\t')) continue;
    final fields = line.split('\t');
    if (fields.length < 3 ||
        (fields[1] != '12h' && fields[1] != '24h') ||
        (fields[2] != '12h' && fields[2] != '24h')) {
      throw StateError('Unexpected clock.format config diff row');
    }
    return fields[1];
  }
  return runtimeValue;
}

void main() {
  test(
    'runtime config is shared across USB, pinned WSS, and reconnects',
    () async {
      final (identity, token) = await _pairOverUsb();
      late TetherUsbConnection usb;
      var original = '';
      var transientUsbValue = '';
      try {
        usb = await _openPairedUsb(identity, token);
        try {
          final list = await usb.command('config list');
          expect(list, contains('OK\tlist'));
          expect(list, contains('clock.format\tenum\twritable'));
          original = await _getClockFormat(usb);
          transientUsbValue = original == '12h' ? '24h' : '12h';

          await _setClockFormat(usb, transientUsbValue);
          expect(await _getClockFormat(usb), transientUsbValue);
        } finally {
          await usb.close();
        }

        // Runtime state is device-global, not tied to the USB session.
        usb = await _openPairedUsb(identity, token);
        try {
          expect(await _getClockFormat(usb), transientUsbValue);
        } finally {
          await usb.close();
        }

        final wss = await TetherWebSocketConnection.connect(
          host: _wifiHost,
          deviceId: identity.deviceId,
          expectedFingerprint: identity.fingerprint,
          pairingToken: token,
        );
        try {
          expect(await wss.command('config list'), contains('clock.format'));
          // This second value is distinct from the preceding USB mutation.
          final output = await wss.command('config set clock.format $original');
          expect(output, contains('OK'));
        } finally {
          await wss.close();
        }

        usb = await _openPairedUsb(identity, token);
        try {
          expect(await _getClockFormat(usb), original);
        } finally {
          await usb.close();
        }

        // Persist coverage is opt-in because auth must first be completed through
        // the private prompt callback. The credential is never included in a
        // command or output.
        if (_adminPassword.isNotEmpty) {
          usb = await _openPairedUsb(identity, token);
          try {
            final auth = await usb.command(
              'auth --prompt',
              onPrompt: (prompt) async =>
                  prompt.field == 'auth.password' ? _adminPassword : null,
            );
            expect(auth, contains('Authorized'));

            // Durable and runtime values can differ before this test. Read the
            // durable baseline only after auth, as config diff is the contract's
            // source for it; no row means durable equals runtime.
            final durableBaseline = _durableClockFormat(
              await usb.command('config diff'),
              original,
            );
            final persistedValue = durableBaseline == '12h' ? '24h' : '12h';
            try {
              await _persistClockFormat(usb, persistedValue);
              expect(await _getClockFormat(usb), persistedValue);
            } finally {
              // Restore NVS first, then restore any pre-existing runtime-only
              // difference. This prevents the test from replacing the original
              // durable baseline with the initial runtime value.
              await _persistClockFormat(usb, durableBaseline);
              if (original != durableBaseline) {
                await _setClockFormat(usb, original);
              }
              expect(await _getClockFormat(usb), original);
              expect(
                _durableClockFormat(await usb.command('config diff'), original),
                durableBaseline,
              );
            }
          } finally {
            await usb.close();
          }
        }
        // Tether exposes no safe reboot command; physical reboot persistence
        // verification remains an Agent A/device-lab responsibility.
      } finally {
        if (original.isNotEmpty) {
          // Always restore the initial runtime value after any mutation,
          // including failures before the optional persistence coverage.
          // This cleanup is deliberately transient and cannot write NVS.
          final cleanupUsb = await _openPairedUsb(identity, token);
          try {
            await _setClockFormat(cleanupUsb, original);
            expect(await _getClockFormat(cleanupUsb), original);
          } finally {
            await cleanupUsb.close();
          }
        }
      }
    },
    skip: _usbPort.isEmpty || _wifiHost.isEmpty
        ? 'Set ESPOS_TETHER_USB_PORT and ESPOS_TETHER_WIFI_HOST for hardware tests'
        : null,
    timeout: const Timeout(Duration(minutes: 2)),
  );

  test(
    'persistent runtime config over pinned WSS survives USB reconnect and restores baseline',
    () async {
      final (identity, token) = await _pairOverUsb();
      final baselineUsb = await _openPairedUsb(identity, token);
      late String originalRuntime;
      try {
        originalRuntime = await _getClockFormat(baselineUsb);
      } finally {
        await baselineUsb.close();
      }

      final wss = await TetherWebSocketConnection.connect(
        host: _wifiHost,
        deviceId: identity.deviceId,
        expectedFingerprint: identity.fingerprint,
        pairingToken: token,
      );
      var durableBaseline = '';
      try {
        final auth = await wss.command(
          'auth --prompt',
          onPrompt: (prompt) async =>
              prompt.field == 'auth.password' ? _adminPassword : null,
        );
        expect(auth, contains('Authorized'));

        durableBaseline = _durableClockFormat(
          await wss.command('config diff'),
          originalRuntime,
        );
        final persistedValue = durableBaseline == '12h' ? '24h' : '12h';
        try {
          await _persistClockFormatWss(wss, persistedValue);

          final verifyUsb = await _openPairedUsb(identity, token);
          try {
            expect(await _getClockFormat(verifyUsb), persistedValue);
            expect(
              _durableClockFormat(
                await verifyUsb.command('config diff'),
                persistedValue,
              ),
              persistedValue,
            );
          } finally {
            await verifyUsb.close();
          }
        } finally {
          // Restore the prior durable value first, then reapply any pre-existing
          // volatile difference without persisting it.
          await _persistClockFormatWss(wss, durableBaseline);
          if (originalRuntime != durableBaseline) {
            await _setClockFormatWss(wss, originalRuntime);
          }
          expect(await _getClockFormatWss(wss), originalRuntime);
          expect(
            _durableClockFormat(
              await wss.command('config diff'),
              originalRuntime,
            ),
            durableBaseline,
          );

          final restoreVerifyUsb = await _openPairedUsb(identity, token);
          try {
            expect(await _getClockFormat(restoreVerifyUsb), originalRuntime);
          } finally {
            await restoreVerifyUsb.close();
          }
        }
      } finally {
        await wss.close();
      }
    },
    skip: _usbPort.isEmpty || _wifiHost.isEmpty || _adminPassword.isEmpty
        ? 'Set USB, Wi-Fi host, and admin-password test variables'
        : null,
    timeout: const Timeout(Duration(minutes: 2)),
  );
}
