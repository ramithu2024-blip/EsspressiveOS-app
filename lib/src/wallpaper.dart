import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:crypto/crypto.dart';

class WallpaperResult {
  WallpaperResult(this.rgb565, this.hash);
  final Uint8List rgb565;
  final String hash;
}

Future<WallpaperResult> convertWallpaper(Uint8List source) async {
  final codec = await ui.instantiateImageCodec(
    source,
    targetWidth: 240,
    targetHeight: 240,
  );
  final frame = await codec.getNextFrame();
  final rgba = (await frame.image.toByteData(
    format: ui.ImageByteFormat.rawRgba,
  ))!.buffer.asUint8List();
  frame.image.dispose();
  final result = Uint8List(240 * 240 * 2);
  for (var i = 0; i < 240 * 240; i++) {
    final r = rgba[i * 4], g = rgba[i * 4 + 1], b = rgba[i * 4 + 2];
    final v = ((r >> 3) << 11) | ((g >> 2) << 5) | (b >> 3);
    result[i * 2] = v >> 8;
    result[i * 2 + 1] = v & 255;
  }
  return WallpaperResult(result, sha256.convert(result).toString());
}
