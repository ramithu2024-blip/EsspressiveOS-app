import 'dart:convert';

class Appearance {
  Appearance.defaults();
  String? clockFont;
  String? dateFont;
  int clockSize = 64, dateSize = 20;
  int clockColor = 0xffcdd6f4, dateColor = 0xffa6adc8;
  int clockX = 120, clockY = 120, dateX = 120, dateY = 174;
  String? wallpaperHash;

  Map<String, Object?> settingsJson() => {
    'schema': 1,
    'clock': {
      'size': clockSize,
      'color': hex(clockColor),
      'center_x': clockX,
      'baseline_y': clockY,
    },
    'date': {
      'size': dateSize,
      'color': hex(dateColor),
      'center_x': dateX,
      'baseline_y': dateY,
    },
  };
  static String hex(int color) =>
      '#${(color & 0xffffff).toRadixString(16).padLeft(6, '0')}';
  String encodeSettings() => jsonEncode(settingsJson());
}
