import 'package:flutter_test/flutter_test.dart';
// ignore: deprecated_member_use
import 'package:flutter/material.dart' show MaterialApp, TextFormField;
import 'package:flutter/widgets.dart' show Scrollable;
import 'package:espos_tether/src/serial_protocol.dart';
import 'package:espos_tether/src/tether_transport.dart';
import 'package:espos_tether/src/appearance.dart';
import 'package:espos_tether/src/bmf.dart';
import 'package:espos_tether/src/device_api.dart';
import 'package:espos_tether/src/setup_wizard.dart';
import 'package:espos_tether/main.dart' show CompanionApp, WifiPreviewState;

import 'dart:io';
import 'dart:typed_data';
import 'dart:convert';

void main() {
  test('serial protocol frames commands, output and unsolicited debug', () async {
    final sent = <String>[];
    final output = <String>[];
    final debug = <String>[];
    final errors = <String>[];
    final progress = <(int, int)>[];
    final protocol = SerialProtocol(
      sent.add,
      onOutput: (_, data) => output.add(data),
      onDebug: debug.add,
      onError: (message) => errors.add(message['error'] as String),
      onProgress: (received, total) => progress.add((received, total)),
    );
    protocol.hello('device-1', 'approved-token');
    expect(jsonDecode(sent.single), {
      'v': 1,
      'type': 'hello',
      'device_id': 'device-1',
      'token': 'approved-token',
    });
    final pending = protocol.command('status');
    expect(jsonDecode(sent.last), {
      'v': 1,
      'type': 'command',
      'id': 1,
      'line': 'status',
    });
    protocol.addData(
      '{"v":1,"type":"debug","data":"boot"}\n'
      '{"v":1,"type":"output","id":1,"data":"ok"}\n',
    );
    expect(await pending, 'ok');
    expect(output, ['ok']);
    expect(debug, ['boot']);
    protocol.addData('{"v":1,"type":"error","error":"pairing rejected"}\n');
    expect(errors, ['pairing rejected']);
    protocol.addData(
      '{"v":1,"type":"progress","phase":"ota","received":1024,"total":4096}\n',
    );
    expect(progress, [(1024, 4096)]);
  });
  test(
    'paired-device identity validates its stable ID and certificate pin',
    () {
      final fingerprint = List.filled(64, 'a').join();
      final identity = TetherDeviceIdentity.fromJson({
        'device_id': 'aabbccddeeff',
        'tls_fingerprint_sha256': fingerprint,
        'firmware_version': '0.2.0',
      });
      expect(identity.deviceId, 'aabbccddeeff');
      expect(identity.fingerprint, fingerprint);
      expect(
        () => TetherDeviceIdentity.fromJson({
          'device_id': 'not-a-device',
          'tls_fingerprint_sha256': fingerprint,
        }),
        throwsFormatException,
      );
    },
  );
  TestWidgetsFlutterBinding.ensureInitialized();
  testWidgets('device setup wizard explains USB-only credential provisioning', (
    tester,
  ) async {
    await tester.pumpWidget(const CompanionApp());
    await tester.pump();
    await tester.scrollUntilVisible(
      find.text('First-time setup wizard · USB only'),
      500,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.tap(find.text('First-time setup wizard · USB only'));
    await tester.pumpAndSettle();
    expect(find.text('Set up your EspOS device'), findsOneWidget);
    expect(find.text('Set up over USB'), findsOneWidget);
    expect(find.text('Wi-Fi network name (SSID)'), findsOneWidget);
    expect(
      find.textContaining('private, non-echo prompts'),
      findsOneWidget,
    );
    expect(
      find.textContaining('never sends setup credentials through the recovery Wi-Fi'),
      findsOneWidget,
    );
  });
  testWidgets('setup failure is visible and non-secret SSID remains available', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        home: SetupWizard(
          ports: const ['/dev/usb-test'],
          selectedPort: '/dev/usb-test',
          onPortChanged: (_) {},
          onRefreshPorts: () async {},
          onSubmit: (_) async => throw StateError('device rejected setup'),
        ),
      ),
    );
    await tester.enterText(find.byType(TextFormField).first, 'Home Network');
    await tester.tap(find.text('Set up over USB'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Setup failed: Bad state:'), findsOneWidget);
    final fields = tester.widgetList<TextFormField>(find.byType(TextFormField));
    expect(fields.single.controller!.text, 'Home Network');
  });
  test('Wi-Fi icon codepoints match the Nerd Fonts mappings', () {
    expect(wifi, 0xf05a9);
    expect(wifiLock, 0xf16bf);
    expect(wifiLockOpen, 0xf16c0);
    expect(wifiSync, 0xf16c7);
    expect(wifiAlert, 0xf16b5);
    expect(wifiCog, 0xf16be);
    expect(connection, 0xf1616);
    expect(iconGlyphs, [
      0xf05a9,
      0xf16bf,
      0xf16c0,
      0xf16be,
      0xf16b5,
      0xf16c7,
      0xf1616,
    ]);
  });
  test(
    'simulator exposes the requested Wi-Fi states and Nerd Font mapping',
    () {
      expect(WifiPreviewState.values.map((state) => state.label), [
        'Connecting',
        'Connected · secured',
        'Connected · open',
        'Connected · security unknown',
        'Connection error',
        'Configuration required',
      ]);
      expect(WifiPreviewState.connecting.codepoint, wifiSync);
      expect(WifiPreviewState.secured.codepoint, wifiLock);
      expect(WifiPreviewState.open.codepoint, wifiLockOpen);
      expect(WifiPreviewState.connected.codepoint, wifi);
      expect(WifiPreviewState.error.codepoint, wifiAlert);
      expect(WifiPreviewState.configuring.codepoint, wifiCog);
    },
  );
  test('appearance settings are bounded schema-v1 values', () {
    final a = Appearance.defaults()
      ..clockX = 239
      ..dateColor = 0xff123abc;
    final json = a.settingsJson();
    expect(json['schema'], 1);
    expect(json['timezone'], 'Etc/UTC');
    a.timezone = 'Australia/Sydney';
    expect(a.settingsJson()['timezone'], 'Australia/Sydney');
    expect((json['clock'] as Map)['center_x'], 239);
    expect((json['date'] as Map)['color'], '#123abc');
  });

  test('device API rejects cleartext HTTP', () {
    expect(() => DeviceApi(Uri.parse('http://192.0.2.1')), throwsArgumentError);
  });

  test('local font includes the configured time and date repertoire', () async {
    const path = '/usr/share/fonts/TTF/FiraCode-Regular.ttf';
    if (!File(path).existsSync()) return;
    final batch = await buildBmf(path, 20);
    expect(String.fromCharCodes(batch.take(4)), 'BMF1');
    expect(batch[4], 1);
    expect(batch[5], dateGlyphs.runes.length);
    expect(ByteData.sublistView(batch).getUint16(6, Endian.little), 20);
    expect(batch.length, greaterThan(12 + dateGlyphs.runes.length * 11));
  });

  test('supplementary Nerd Font glyphs use BMF2 uint32 records', () async {
    const path = '/usr/share/fonts/TTF/FantasqueSansMNerdFontMono-Regular.ttf';
    if (!File(path).existsSync()) return;
    final batch = await buildBmf(path, 20, runes: iconGlyphs);
    expect(String.fromCharCodes(batch.take(4)), 'BMF2');
    expect(batch[4], 2);
    expect(batch[5], 7);
    final data = ByteData.sublistView(batch);
    for (var i = 0; i < iconGlyphs.length; i++) {
      expect(data.getUint32(12 + i * 13, Endian.little), iconGlyphs[i]);
    }
  });

  test(
    'bundled fallback produces firmware-shaped persistent icon batches',
    () async {
      const path = '/usr/share/fonts/TTF/FiraCode-Regular.ttf';
      if (!File(path).existsSync()) return;
      final a = Appearance.defaults()
        ..clockFont = path
        ..dateFont = path;
      const base = 'https://assets.example.org/v2';
      final files = await buildAssets(a, null, assetBaseUrl: base);
      final manifest = jsonDecode(
        String.fromCharCodes(files['appearance-v1.json']!),
      ) as Map<String, dynamic>;
      final icons = manifest['icons'] as Map<String, dynamic>;
      expect(manifest['icon_font'], 'FantasqueSansM Nerd Font Bold fallback');
      expect(manifest['palette_url'], '$base/palette.json');
      final palette = jsonDecode(
        String.fromCharCodes(files['palette.json']!),
      ) as Map<String, dynamic>;
      expect(palette['schema'], 1);
      final colors = palette['colors'] as Map<String, dynamic>;
      expect(colors.keys, ['clock', 'date', 'wifi', 'companion']);
      for (final url in colors.values) {
        expect(url, startsWith('$base/'));
        final resource = files[url.toString().split('/').last]!;
        expect(jsonDecode(String.fromCharCodes(resource)), {
          'schema': 1,
          'value': matches(RegExp(r'^#[0-9A-F]{6}$')),
        });
      }
      expect(icons.keys, iconNames);
      expect(manifest['status_bar'], {
        'wifi': {'size': 48, 'color': 'wifi', 'center_x': 120, 'center_y': 32},
        'companion': {
          'size': 48,
          'color': 'companion',
          'center_x': 160,
          'center_y': 32,
        },
      });
      for (final entry in icons.entries) {
        final spec = entry.value as Map<String, dynamic>;
        expect(spec['persistent'], isTrue);
        expect(spec['codepoint'], isA<int>());
        final batch = files[spec['batch_url'].toString().split('/').last]!;
        expect(batch[5], 1);
        expect(ByteData.sublistView(batch).getUint16(6, Endian.little), 48);
        expect(batch[16], greaterThanOrEqualTo(20));
        expect(batch[17], greaterThanOrEqualTo(20));
      }
    },
  );
}
