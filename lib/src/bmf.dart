import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:crypto/crypto.dart';
// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'appearance.dart';

const clockGlyphs = '0123456789:AMP ';
const dateGlyphs =
    '0123456789:-ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz, ';
const glyphs = dateGlyphs;
const wifi = 0xf05a9;
const wifiLock = 0xf16bf;
const wifiLockOpen = 0xf16c0;
const wifiCog = 0xf16be;
const wifiAlert = 0xf16b5;
const wifiSync = 0xf16c7;
const connection = 0xf1616;
const iconNames = <String>[
  'nf-md-wifi',
  'nf-md-wifi_lock',
  'nf-md-wifi_lock_open',
  'nf-md-wifi_cog',
  'nf-md-wifi_alert',
  'nf-md-wifi_sync',
  'nf-md-connection',
];
const iconGlyphs = <int>[
  wifi,
  wifiLock,
  wifiLockOpen,
  wifiCog,
  wifiAlert,
  wifiSync,
  connection,
];

/// Reads Unicode coverage from the SFNT cmap table (formats 4 and 12).
bool fontContainsRunes(Uint8List data, Iterable<int> wanted) {
  final d = ByteData.sublistView(data);
  int u16(int p) => d.getUint16(p);
  int u32(int p) => d.getUint32(p);
  if (data.length < 12) return false;
  final tables = u16(4);
  var cmap = -1;
  for (var i = 0; i < tables; i++) {
    final p = 12 + i * 16;
    if (p + 16 > data.length) return false;
    if (String.fromCharCodes(data.sublist(p, p + 4)) == 'cmap') {
      cmap = u32(p + 8);
    }
  }
  if (cmap < 0 || cmap + 4 > data.length) return false;
  final count = u16(cmap + 2);
  final subtables = <int>[];
  for (var i = 0; i < count; i++) {
    final p = cmap + 4 + i * 8;
    if (p + 8 <= data.length) subtables.add(cmap + u32(p + 4));
  }
  bool has(int rune) {
    for (final p in subtables) {
      if (p + 2 > data.length) continue;
      final format = u16(p);
      if (format == 12 && p + 16 <= data.length) {
        final n = u32(p + 12);
        for (var i = 0; i < n; i++) {
          final g = p + 16 + i * 12;
          if (g + 12 > data.length) break;
          if (rune >= u32(g) && rune <= u32(g + 4)) return u32(g + 8) != 0;
        }
      } else if (format == 4 && rune <= 0xffff && p + 14 <= data.length) {
        final n = u16(p + 6) ~/ 2;
        final end = p + 14;
        final starts = end + n * 2 + 2;
        final deltas = starts + n * 2;
        final offsets = deltas + n * 2;
        for (var i = 0; i < n; i++) {
          final e = u16(end + i * 2), s = u16(starts + i * 2);
          if (rune < s || rune > e) continue;
          final delta = d.getInt16(deltas + i * 2);
          final ro = u16(offsets + i * 2);
          if (ro == 0) return ((rune + delta) & 0xffff) != 0;
          final glyphPos = offsets + i * 2 + ro + (rune - s) * 2;
          return glyphPos + 2 <= data.length &&
              ((u16(glyphPos) + delta) & 0xffff) != 0;
        }
      }
    }
    return false;
  }

  return wanted.every(has);
}

/// BMF1: the exact version-1 12-byte header / 11-byte record format used by firmware.
Future<Uint8List> buildBmf(
  String fontPath,
  int size, {
  List<int>? runes,
  bool clockFace = false,
}) async {
  final selectedGlyphs =
      runes ?? (clockFace ? clockGlyphs.runes.toList() : glyphs.runes.toList());
  final font = File(fontPath);
  if (!await font.exists()) {
    throw FileSystemException('Font file not found', fontPath);
  }
  final fontData = await font.readAsBytes();
  return buildBmfBytes(fontData, size, runes: selectedGlyphs);
}

Future<Uint8List> buildBmfBytes(
  Uint8List fontData,
  int size, {
  List<int>? runes,
  bool bold = false,
}) async {
  final selectedGlyphs = runes ?? glyphs.runes.toList();
  final bmf2 = selectedGlyphs.any((rune) => rune > 0xffff);
  final recordSize = bmf2 ? 13 : 11;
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
  var offset = 12 + selectedGlyphs.length * recordSize;
  for (final rune in selectedGlyphs) {
    final ch = String.fromCharCode(rune);
    if (ch == ' ') {
      final rec = ByteData(recordSize);
      var field = 0;
      if (bmf2) {
        rec.setUint32(field, rune, Endian.little);
        field += 4;
      } else {
        rec.setUint16(field, rune, Endian.little);
        field += 2;
      }
      rec.setUint8(field++, 1);
      rec.setUint8(field++, 1);
      rec.setInt8(field++, 0);
      rec.setInt8(field++, 0);
      rec.setUint8(field++, (size * 0.34).round().clamp(1, 255));
      rec.setUint16(field++, offset, Endian.little);
      rec.setUint16(field, 1, Endian.little);
      records.add(rec.buffer.asUint8List());
      bitmaps.add([0]);
      offset++;
      continue;
    }
    final tp = TextPainter(
      text: TextSpan(
        text: ch,
        style: TextStyle(
          fontFamily: loader.family,
          fontSize: size.toDouble(),
          fontWeight: bold ? FontWeight.w700 : FontWeight.w400,
        ),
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
    final rec = ByteData(recordSize);
    var field = 0;
    if (bmf2) {
      rec.setUint32(field, rune, Endian.little);
      field += 4;
    } else {
      rec.setUint16(field, rune, Endian.little);
      field += 2;
    }
    rec
      ..setUint8(field++, width)
      ..setUint8(field++, height)
      ..setInt8(field++, left - 2)
      ..setInt8(field++, top - (baseline.round() + 2))
      ..setUint8(field++, tp.width.round().clamp(0, 255))
      ..setUint16(field, offset, Endian.little);
    field += 2;
    rec.setUint16(field, packed.length, Endian.little);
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
    ..setUint8(3, bmf2 ? 50 : 49)
    ..setUint8(4, bmf2 ? 2 : 1)
    ..setUint8(5, selectedGlyphs.length)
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
  Uint8List? wallpaper, {
  String assetBaseUrl = 'https://raw.githubusercontent.com/ramithu2024-blip/EsspressiveOS-assets/main',
}) async {
  final base = assetBaseUrl.trim().replaceAll(RegExp(r'/+$'), '');
  final baseUri = Uri.tryParse(base);
  if (baseUri == null || baseUri.scheme != 'https' || baseUri.host.isEmpty) {
    throw ArgumentError.value(assetBaseUrl, 'assetBaseUrl', 'must be HTTPS');
  }
  if (a.clockFont == null || a.dateFont == null) {
    throw StateError(
      'Import both a clock font and a date font before exporting.',
    );
  }
  final out = <String, Uint8List>{};
  final clock = await buildBmf(a.clockFont!, a.clockSize, clockFace: true);
  final date = await buildBmf(a.dateFont!, a.dateSize);
  var iconPath = a.iconOverrideFont;
  if (iconPath != null &&
      !fontContainsRunes(await File(iconPath).readAsBytes(), iconGlyphs)) {
    throw StateError(
      'The explicit icon-font override does not contain all required Nerd Font glyphs.',
    );
  }
  Uint8List iconFontData;
  String iconFontMetadata;
  if (iconPath != null) {
    iconFontData = await File(iconPath).readAsBytes();
    iconFontMetadata = 'explicit icon-font override';
  } else {
    final clockData = await File(a.clockFont!).readAsBytes();
    final dateData = await File(a.dateFont!).readAsBytes();
    if (fontContainsRunes(clockData, iconGlyphs)) {
      iconFontData = clockData;
      iconFontMetadata = 'selected text font';
    } else if (fontContainsRunes(dateData, iconGlyphs)) {
      iconFontData = dateData;
      iconFontMetadata = 'selected text font';
    } else {
      iconFontData = (await rootBundle.load(
        'assets/fonts/FantasqueSansMNerdFontMono-Bold.ttf',
      )).buffer.asUint8List();
      iconFontMetadata = 'FantasqueSansM Nerd Font Bold fallback';
    }
  }
  String add(String prefix, Uint8List data) {
    final name =
        '$prefix-${sha256.convert(data)}.${prefix == 'wallpaper' ? 'rgb565be' : 'bmf'}';
    out[name] = data;
    return '$base/$name';
  }

  String addColorResource(String key, int color) {
    final value = Appearance.hex(color).toUpperCase();
    final bytes = Uint8List.fromList(
      utf8.encode(
        const JsonEncoder.withIndent('  ')
            .convert({'schema': 1, 'value': value}),
      ),
    );
    final name = 'color-$key-${sha256.convert(bytes)}.json';
    out[name] = bytes;
    return '$base/$name';
  }

  add('font-clock', clock);
  add('font-date', date);
  final palette = <String, String>{
    'clock': addColorResource('clock', a.clockColor),
    'date': addColorResource('date', a.dateColor),
    'wifi': addColorResource('wifi', a.statusWifiColor),
    'companion': addColorResource('companion', a.statusCompanionColor),
  };
  for (var i = 0; i < iconGlyphs.length; i++) {
    final iconSize = iconNames[i] == 'nf-md-connection'
        ? a.statusCompanionSize
        : a.statusWifiSize;
    add(
      'icon-${iconNames[i]}',
      await buildBmfBytes(
        iconFontData,
        iconSize,
        runes: [iconGlyphs[i]],
        bold: true,
      ),
    );
  }
  final manifest = {
    'schema': 1,
    'palette_url': '$base/palette.json',
    'wallpaper_url': wallpaper == null ? '' : add('wallpaper', wallpaper),
    'font_cache_limit_bytes': 1572864,
    'icon_font': iconFontMetadata,
    'status_bar': {
      'wifi': {
        'size': a.statusWifiSize,
        'color': 'wifi',
        'center_x': a.statusWifiX,
        'center_y': a.statusWifiY,
      },
      'companion': {
        'size': a.statusCompanionSize,
        'color': 'companion',
        'center_x': a.statusCompanionX,
        'center_y': a.statusCompanionY,
      },
    },
    'icons': {
      for (var i = 0; i < iconGlyphs.length; i++)
        iconNames[i]: {
          'codepoint': iconGlyphs[i],
          'size': iconNames[i] == 'nf-md-connection'
              ? a.statusCompanionSize
              : a.statusWifiSize,
          'batch_url':
              '$base/${out.keys.firstWhere((k) => k.startsWith('icon-${iconNames[i]}-'))}',
          'persistent': const {
            'nf-md-wifi',
            'nf-md-wifi_lock',
            'nf-md-wifi_lock_open',
            'nf-md-wifi_sync',
            'nf-md-wifi_alert',
            'nf-md-wifi_cog',
            'nf-md-connection',
          }.contains(iconNames[i]),
        },
    },
    'clock': {
      'family': a.clockFont?.split(Platform.pathSeparator).last ?? 'Sans',
      'weight': 'Regular',
      'size': a.clockSize,
      'color': 'clock',
      'center_x': a.clockX,
      'baseline_y': a.clockY,
      'batch_url':
          '$base/${out.keys.firstWhere((k) => k.startsWith('font-clock-'), orElse: () => 'font-clock.bmf')}',
    },
    'date': {
      'family': a.dateFont?.split(Platform.pathSeparator).last ?? 'Sans',
      'weight': 'Regular',
      'size': a.dateSize,
      'color': 'date',
      'center_x': a.dateX,
      'baseline_y': a.dateY,
      'batch_url':
          '$base/${out.keys.firstWhere((k) => k.startsWith('font-date-'), orElse: () => 'font-date.bmf')}',
    },
  };
  out['appearance-v1.json'] = Uint8List.fromList(
    utf8.encode(const JsonEncoder.withIndent('  ').convert(manifest)),
  );
  out['palette.json'] = Uint8List.fromList(
    utf8.encode(
      const JsonEncoder.withIndent('  ')
          .convert({'schema': 1, 'colors': palette}),
    ),
  );
  return out;
}
