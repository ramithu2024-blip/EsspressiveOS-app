import 'dart:convert';

class Appearance {
  Appearance.defaults();
  static const timezones = <String>[
    'Etc/UTC',
    'America/Anchorage',
    'America/Chicago',
    'America/Denver',
    'America/Los_Angeles',
    'America/Mexico_City',
    'America/New_York',
    'America/Phoenix',
    'America/Sao_Paulo',
    'America/Toronto',
    'America/Vancouver',
    'Asia/Bangkok',
    'Asia/Dubai',
    'Asia/Hong_Kong',
    'Asia/Kathmandu',
    'Asia/Kolkata',
    'Asia/Seoul',
    'Asia/Shanghai',
    'Asia/Singapore',
    'Asia/Tokyo',
    'Australia/Adelaide',
    'Australia/Brisbane',
    'Australia/Perth',
    'Australia/Sydney',
    'Europe/Berlin',
    'Europe/Dublin',
    'Europe/Helsinki',
    'Europe/London',
    'Europe/Moscow',
    'Europe/Paris',
    'Europe/Reykjavik',
    'Africa/Johannesburg',
    'Pacific/Auckland',
    'Pacific/Honolulu',
  ];
  String timezone = 'Etc/UTC';
  bool clock24Hour = true;
  String dateFormat = '%Y-%m-%d';
  String? clockFont;
  String? dateFont;
  String? iconFont;
  String? iconOverrideFont;
  bool iconFontHasRequiredGlyphs = false;
  int clockSize = 64, dateSize = 20;
  int clockColor = 0xffcdd6f4, dateColor = 0xffa6adc8;
  int clockX = 120, clockY = 120, dateX = 120, dateY = 174;
  int statusWifiSize = 48, statusWifiColor = 0xffcdd6f4;
  int statusWifiX = 120, statusWifiY = 32;
  int statusCompanionSize = 48, statusCompanionColor = 0xff89dceb;
  int statusCompanionX = 160, statusCompanionY = 32;
  String? wallpaperHash;

  Map<String, Object?> settingsJson() => {
    'schema': 1,
    'timezone': timezone,
    'clock_format': clock24Hour ? '24h' : '12h',
    'date_format': dateFormat,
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
