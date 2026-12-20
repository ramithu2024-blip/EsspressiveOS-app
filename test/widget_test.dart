import 'package:flutter_test/flutter_test.dart';
import 'package:esspressiveos_app/src/appearance.dart';
import 'package:esspressiveos_app/src/bmf.dart';
import 'package:esspressiveos_app/src/device_api.dart';

import 'dart:io';
import 'dart:typed_data';

void main() {
  test('appearance settings are bounded schema-v1 values', () {
    final a = Appearance.defaults()
      ..clockX = 239
      ..dateColor = 0xff123abc;
    final json = a.settingsJson();
    expect(json['schema'], 1);
    expect((json['clock'] as Map)['center_x'], 239);
    expect((json['date'] as Map)['color'], '#123abc');
  });

  test('device API rejects cleartext HTTP', () {
    expect(() => DeviceApi(Uri.parse('http://192.0.2.1')), throwsArgumentError);
  });

  test('local font is encoded as a valid BMF1 twelve-glyph batch', () async {
    const path = '/usr/share/fonts/TTF/FiraCode-Regular.ttf';
    if (!File(path).existsSync()) return;
    final batch = await buildBmf(path, 20);
    expect(String.fromCharCodes(batch.take(4)), 'BMF1');
    expect(batch[4], 1);
    expect(batch[5], 12);
    expect(ByteData.sublistView(batch).getUint16(6, Endian.little), 20);
    expect(batch.length, greaterThan(12 + 12 * 11));
  });
}
