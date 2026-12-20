import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:crypto/crypto.dart';
// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'appearance.dart';

const glyphs = '0123456789:-';

/// BMF1: the exact version-1 12-byte header / 11-byte record format used by firmware.
Future<Uint8List> buildBmf(String fontPath, int size) async {
  final font = File(fontPath);
  if (!await font.exists()) {
    throw FileSystemException('Font file not found', fontPath);
  }
  final fontData = await font.readAsBytes();
  final loader =
      FontLoader(
        'LocalBmf${sha256.convert(fontData).toString().substring(0, 12)}',
      )..addFont(
        Future.value(
          ByteData.view(
            fontData.buffer,
            fontData.offsetInBytes,
            fontData.lengthInBytes,
          ),
        ),
      );
  await loader.load();
  final records = BytesBuilder(), bitmaps = BytesBuilder();
  var offset = 12 + glyphs.length * 11;
  for (final rune in glyphs.runes) {
    final ch = String.fromCharCode(rune);
    final tp = TextPainter(
      text: TextSpan(
        text: ch,
        style: TextStyle(fontFamily: loader.family, fontSize: size.toDouble()),
      ),
      textDirection: TextDirection.ltr,
    )..layout();
    final canvasWidth = (tp.width.ceil() + 4).clamp(1, 255);
    final canvasHeight = (tp.height.ceil() + 4).clamp(1, 255);
    final recorder = ui.PictureRecorder(), canvas = Canvas(recorder);
    final baseline = tp.computeDistanceToActualBaseline(
      TextBaseline.alphabetic,
    );
    tp.paint(canvas, const Offset(2, 2));
    final image = await recorder.endRecording().toImage(
      canvasWidth,
      canvasHeight,
    );
    final rgba = (await image.toByteData(format: ui.ImageByteFormat.rawRgba))!
        .buffer
        .asUint8List();
    image.dispose();
    var left = canvasWidth, top = canvasHeight, right = 0, bottom = 0;
    for (var y = 0; y < canvasHeight; y++) {
      for (var x = 0; x < canvasWidth; x++) {
        if (rgba[(y * canvasWidth + x) * 4 + 3] != 0) {
          if (x < left) left = x;
          if (x >= right) right = x + 1;
          if (y < top) top = y;
          if (y >= bottom) bottom = y + 1;
        }
      }
    }
    if (right <= left || bottom <= top) throw StateError('Empty glyph: $ch');
    final width = right - left, height = bottom - top;
    final packed = Uint8List((width * height + 1) ~/ 2);
    for (var i = 0; i < width * height; i++) {
      final src = ((top + i ~/ width) * canvasWidth + left + i % width) * 4 + 3;
      final alpha = (rgba[src] * 15 / 255).round();
      packed[i ~/ 2] |= alpha << (i.isEven ? 4 : 0);
    }
    final rec = ByteData(11)
      ..setUint16(0, rune, Endian.little)
      ..setUint8(2, width)
      ..setUint8(3, height)
      ..setInt8(4, left - 2)
      ..setInt8(5, top - (baseline.round() + 2))
      ..setUint8(6, tp.width.round().clamp(0, 255))
      ..setUint16(7, offset, Endian.little)
      ..setUint16(9, packed.length, Endian.little);
    records.add(rec.buffer.asUint8List());
    bitmaps.add(packed);
    offset += packed.length;
  }
  final body = Uint8List.fromList([
    ...records.takeBytes(),
    ...bitmaps.takeBytes(),
  ]);
  final header = ByteData(12)
    ..setUint8(0, 66)
    ..setUint8(1, 77)
    ..setUint8(2, 70)
    ..setUint8(3, 49)
    ..setUint8(4, 1)
    ..setUint8(5, glyphs.length)
    ..setUint16(6, size, Endian.little)
    ..setUint32(8, _crc32(body), Endian.little);
  return Uint8List.fromList([...header.buffer.asUint8List(), ...body]);
}

int _crc32(List<int> bytes) {
  var crc = 0xffffffff;
  for (final b in bytes) {
    crc ^= b;
    for (var j = 0; j < 8; j++) {
      crc = (crc >> 1) ^ ((crc & 1) != 0 ? 0xedb88320 : 0);
    }
  }
  return (~crc) & 0xffffffff;
}

Future<Map<String, Uint8List>> buildAssets(
  Appearance a,
  Uint8List? wallpaper,
) async {
  if (a.clockFont == null || a.dateFont == null) {
    throw StateError(
      'Import both a clock font and a date font before exporting.',
    );
  }
  final out = <String, Uint8List>{};
  final clock = await buildBmf(a.clockFont!, a.clockSize);
  final date = await buildBmf(a.dateFont!, a.dateSize);
  String add(String prefix, Uint8List data) {
    final name =
        '$prefix-${sha256.convert(data)}.${prefix == 'wallpaper' ? 'rgb565be' : 'bmf'}';
    out[name] = data;
    return name;
  }

  add('font-clock', clock);
  add('font-date', date);
  final manifest = {
    'schema': 1,
    'wallpaper_url': wallpaper == null ? '' : add('wallpaper', wallpaper),
    'font_cache_limit_bytes': 1572864,
    'clock': {
      'family': a.clockFont?.split(Platform.pathSeparator).last ?? 'Sans',
      'weight': 'Regular',
      'size': a.clockSize,
      'color': Appearance.hex(a.clockColor),
      'center_x': a.clockX,
      'baseline_y': a.clockY,
      'batch_url': out.keys.firstWhere(
        (k) => k.startsWith('font-clock-'),
        orElse: () => 'font-clock.bmf',
      ),
    },
    'date': {
      'family': a.dateFont?.split(Platform.pathSeparator).last ?? 'Sans',
      'weight': 'Regular',
      'size': a.dateSize,
      'color': Appearance.hex(a.dateColor),
      'center_x': a.dateX,
      'baseline_y': a.dateY,
      'batch_url': out.keys.firstWhere(
        (k) => k.startsWith('font-date-'),
        orElse: () => 'font-date.bmf',
      ),
    },
  };
  out['appearance-v1.json'] = Uint8List.fromList(
    utf8.encode(const JsonEncoder.withIndent('  ').convert(manifest)),
  );
  return out;
}
