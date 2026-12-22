import 'package:flutter_test/flutter_test.dart';
import 'package:espos_tether/src/appearance.dart';
import 'package:espos_tether/src/bmf.dart';
import 'package:espos_tether/src/device_api.dart';
import 'package:espos_tether/main.dart' show WifiPreviewState;

import 'dart:io';
import 'dart:typed_data';
import 'dart:convert';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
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
