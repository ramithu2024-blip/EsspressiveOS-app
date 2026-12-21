import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:file_selector/file_selector.dart';
// ignore: deprecated_member_use
import 'package:flutter/material.dart';

import 'src/appearance.dart';
import 'src/bmf.dart';
import 'src/device_api.dart';
import 'src/wallpaper.dart';

void main() => runApp(const CompanionApp());

class CompanionApp extends StatelessWidget {
  const CompanionApp({super.key});
  @override
  Widget build(BuildContext context) => MaterialApp(
    title: 'Esspressive OS',
    theme: ThemeData(
      colorSchemeSeed: const Color(0xff8bd5ca),
      brightness: Brightness.dark,
      useMaterial3: true,
    ),
    home: const Studio(),
  );
}

class Studio extends StatefulWidget {
  const Studio({super.key});
  @override
  State<Studio> createState() => _StudioState();
}

class _StudioState extends State<Studio> {
  final appearance = Appearance.defaults();
  final host = TextEditingController();
  Uint8List? wallpaper;
  String status = 'Ready · assets are generated locally';
  bool busy = false;
  WifiPreviewState wifiState = WifiPreviewState.connected;

  Future<void> pickFont(bool clock) async {
    final f = await openFile(
      acceptedTypeGroups: [
        const XTypeGroup(label: 'Font files', extensions: ['ttf', 'otf']),
      ],
    );
    if (f == null) return;
    setState(
      () =>
          clock ? appearance.clockFont = f.path : appearance.dateFont = f.path,
    );
  }

  Future<void> pickIconFont() async {
    final f = await openFile(
      acceptedTypeGroups: [
        const XTypeGroup(label: 'Font files', extensions: ['ttf', 'otf']),
      ],
    );
    if (f == null) return;
    try {
      final data = await File(f.path).readAsBytes();
      setState(() {
        appearance.iconOverrideFont = f.path;
        appearance.iconFontHasRequiredGlyphs = fontContainsRunes(
          data,
          iconGlyphs,
        );
        appearance.iconFont = f.path;
      });
    } catch (e) {
      setState(() => status = 'Icon font error: $e');
    }
  }

  Future<void> pickWallpaper() async {
    final f = await openFile(
      acceptedTypeGroups: [
        const XTypeGroup(
          label: 'Images',
          extensions: ['png', 'jpg', 'jpeg', 'webp', 'bmp'],
        ),
      ],
    );
    if (f == null) return;
    try {
      final result = await convertWallpaper(await f.readAsBytes());
      setState(() {
        wallpaper = result.rgb565;
        appearance.wallpaperHash = result.hash;
      });
    } catch (e) {
      setState(() => status = 'Wallpaper error: $e');
    }
  }

  Future<void> export() async {
    setState(() => busy = true);
    try {
      final dir = await getDirectoryPath();
      if (dir == null) return;
      final files = await buildAssets(appearance, wallpaper);
      final out = Directory('$dir/esspressive-assets');
      await out.create(recursive: true);
      for (final entry in files.entries) {
        await File('${out.path}/${entry.key}').writeAsBytes(entry.value);
      }
      setState(
        () => status =
            'Exported ${files.length} content-addressed files to ${out.path}',
      );
    } catch (e) {
      setState(() => status = 'Export failed: $e');
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> push() async {
    final uri = Uri.tryParse(host.text.trim());
    if (uri == null || uri.scheme != 'https') {
      setState(() => status = 'Device URL must use HTTPS');
      return;
    }
    setState(() => busy = true);
    try {
      final api = DeviceApi(uri);
      await api.putSettings(appearance.settingsJson());
      setState(
        () => status = 'Settings sent over HTTPS. Export assets and publish them to your configured asset host.',
      );
    } catch (e) {
      setState(() => status = 'Device API: $e');
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(
      title: const Text('Esspressive OS Studio'),
      actions: [
        Padding(
          padding: const EdgeInsets.all(12),
          child: FilledButton.icon(
            onPressed: busy ? null : export,
            icon: const Icon(Icons.archive_outlined),
            label: const Text('Export assets'),
          ),
        ),
      ],
    ),
    body: LayoutBuilder(
      builder: (context, box) {
        final controls = ListView(
          padding: const EdgeInsets.all(20),
          children: [
            const Text(
              'Appearance',
              style: TextStyle(fontSize: 22, fontWeight: FontWeight.bold),
            ),
            const SizedBox(height: 12),
            DropdownButtonFormField<String>(
              initialValue: appearance.timezone,
              decoration: const InputDecoration(
                labelText: 'Timezone (IANA)',
                helperText: 'DST is applied automatically by the device',
              ),
              items: Appearance.timezones
                  .map(
                    (zone) => DropdownMenuItem(value: zone, child: Text(zone)),
                  )
                  .toList(),
              onChanged: (zone) {
                if (zone != null) setState(() => appearance.timezone = zone);
              },
            ),
            DropdownButtonFormField<bool>(
              initialValue: appearance.clock24Hour,
              decoration: const InputDecoration(labelText: 'Clock format'),
              items: const [
                DropdownMenuItem(value: true, child: Text('24-hour')),
                DropdownMenuItem(
                  value: false,
                  child: Text('12-hour with AM/PM'),
                ),
              ],
              onChanged: (value) {
                if (value != null) {
                  setState(() => appearance.clock24Hour = value);
                }
              },
            ),
            DropdownButtonFormField<String>(
              initialValue: appearance.dateFormat,
              decoration: const InputDecoration(labelText: 'Date format'),
              items: const [
                DropdownMenuItem(value: '%Y-%m-%d', child: Text('YYYY-MM-DD')),
                DropdownMenuItem(value: '%d/%m/%Y', child: Text('DD/MM/YYYY')),
                DropdownMenuItem(value: '%m/%d/%Y', child: Text('MM/DD/YYYY')),
                DropdownMenuItem(value: '%d.%m.%Y', child: Text('DD.MM.YYYY')),
                DropdownMenuItem(
                  value: '%b %d, %Y',
                  child: Text('Mon DD, YYYY'),
                ),
                DropdownMenuItem(value: '%d %b %Y', child: Text('DD Mon YYYY')),
                DropdownMenuItem(
                  value: '%A, %B %d',
                  child: Text('Weekday, Month DD'),
                ),
                DropdownMenuItem(
                  value: '%a %d %b',
                  child: Text('Weekday DD Mon'),
                ),
              ],
              onChanged: (value) {
                if (value != null) {
                  setState(() => appearance.dateFormat = value);
                }
              },
            ),
            _fontCard('Clock', true),
            _fontCard('Date', false),
            DropdownButtonFormField<WifiPreviewState>(
              initialValue: wifiState,
              decoration: const InputDecoration(
                labelText: 'Simulator Wi-Fi status',
              ),
              items: WifiPreviewState.values
                  .map(
                    (value) => DropdownMenuItem(
                      value: value,
                      child: Text(value.label),
                    ),
                  )
                  .toList(),
              onChanged: (value) {
                if (value != null) setState(() => wifiState = value);
              },
            ),
            ListTile(
              title: const Text('Wi-Fi status icon font'),
              subtitle: Text(
                appearance.iconOverrideFont == null
                    ? 'Automatic: text font if complete, otherwise FantasqueSansM Nerd Font'
                    : '${appearance.iconOverrideFont!.split(Platform.pathSeparator).last} · ${appearance.iconFontHasRequiredGlyphs ? 'all icons found' : 'missing glyphs; fallback used'}',
              ),
              trailing: OutlinedButton(
                onPressed: pickIconFont,
                child: const Text('Override'),
              ),
            ),
            ListTile(
              title: const Text('Wallpaper'),
              subtitle: Text(
                wallpaper == null
                    ? 'Optional · RGB565 240×240'
                    : 'Converted · ${appearance.wallpaperHash?.substring(0, 12) ?? 'ready'}…',
              ),
              trailing: OutlinedButton(
                onPressed: pickWallpaper,
                child: const Text('Choose image'),
              ),
            ),
            _color('Clock color', true),
            _color('Date color', false),
            _slider(
              'Clock size',
              appearance.clockSize.toDouble(),
              12,
              64,
              (v) => setState(() => appearance.clockSize = v.round()),
              '${appearance.clockSize}px',
            ),
            _slider(
              'Date size',
              appearance.dateSize.toDouble(),
              8,
              32,
              (v) => setState(() => appearance.dateSize = v.round()),
              '${appearance.dateSize}px',
            ),
            _slider(
              'Clock position X',
              appearance.clockX.toDouble(),
              0,
              239,
              (v) => setState(() => appearance.clockX = v.round()),
              '${appearance.clockX}',
            ),
            _slider(
              'Clock baseline Y',
              appearance.clockY.toDouble(),
              0,
              239,
              (v) => setState(() => appearance.clockY = v.round()),
              '${appearance.clockY}',
            ),
            _slider(
              'Date position X',
              appearance.dateX.toDouble(),
              0,
              239,
              (v) => setState(() => appearance.dateX = v.round()),
              '${appearance.dateX}',
            ),
            _slider(
              'Date baseline Y',
              appearance.dateY.toDouble(),
              0,
              239,
              (v) => setState(() => appearance.dateY = v.round()),
              '${appearance.dateY}',
            ),
            const Divider(height: 32),
            const Text(
              'Device · HTTPS only',
              style: TextStyle(fontSize: 18, fontWeight: FontWeight.w600),
            ),
            TextField(
              controller: host,
              decoration: const InputDecoration(
                labelText: 'Device base URL',
                hintText: 'https://device.example',
              ),
            ),
            const SizedBox(height: 8),
            OutlinedButton.icon(
              onPressed: busy ? null : push,
              icon: const Icon(Icons.sync),
              label: const Text('Send appearance settings'),
            ),
            const SizedBox(height: 12),
            Text(status, style: Theme.of(context).textTheme.bodySmall),
            const SizedBox(height: 12),
            const Text('Official Nerd Font glyph gallery'),
            Wrap(
              spacing: 10,
              runSpacing: 8,
              children: List.generate(iconGlyphs.length, (i) {
                return Tooltip(
                  message:
                      '${iconNames[i]} · U+${iconGlyphs[i].toRadixString(16).toUpperCase()}',
                  child: Text(
                    String.fromCharCode(iconGlyphs[i]),
                    style: const TextStyle(
                      fontFamily: 'FantasqueNerd',
                      fontSize: 28,
                    ),
                  ),
                );
              }),
            ),
            const SizedBox(height: 12),
            const Text(
              'Wi-Fi credentials are never requested, stored, or transmitted.',
              style: TextStyle(color: Colors.tealAccent),
            ),
          ],
        );
        final preview = Center(
          child: CircularPreview(
            appearance: appearance,
            wallpaper: wallpaper,
            wifiState: wifiState,
          ),
        );
        return box.maxWidth > 850
            ? Row(
                children: [
                  Expanded(flex: 3, child: controls),
                  Expanded(flex: 2, child: preview),
                ],
              )
            : Column(
                children: [
                  SizedBox(height: 300, child: preview),
                  Expanded(child: controls),
                ],
              );
      },
    ),
  );

  Widget _fontCard(String label, bool clock) {
    final path = clock ? appearance.clockFont : appearance.dateFont;
    return ListTile(
      contentPadding: EdgeInsets.zero,
      title: Text('$label font'),
      subtitle: Text(
        path == null
            ? 'Choose a local TTF or OTF file'
            : path.split(Platform.pathSeparator).last,
      ),
      trailing: OutlinedButton(
        onPressed: () => pickFont(clock),
        child: const Text('Import'),
      ),
    );
  }

  Widget _color(String label, bool clock) => ListTile(
    contentPadding: EdgeInsets.zero,
    title: Text(label),
    trailing: Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Container(
          width: 22,
          height: 22,
          decoration: BoxDecoration(
            color: Color(clock ? appearance.clockColor : appearance.dateColor),
            shape: BoxShape.circle,
          ),
        ),
        const SizedBox(width: 8),
        IconButton(
          onPressed: () async {
            final c = await showDialog<int>(
              context: context,
              builder: (_) => ColorDialog(
                initial: clock ? appearance.clockColor : appearance.dateColor,
              ),
            );
            if (c != null) {
              setState(
                () => clock
                    ? appearance.clockColor = c
                    : appearance.dateColor = c,
              );
            }
          },
          icon: const Icon(Icons.palette_outlined),
        ),
      ],
    ),
  );
  Widget _slider(
    String label,
    double value,
    double min,
    double max,
    ValueChanged<double> onChanged,
    String suffix,
  ) => Column(
    children: [
      Row(
        children: [
          Expanded(child: Text(label)),
          Text(suffix),
        ],
      ),
      Slider(
        value: value.clamp(min, max),
        min: min,
        max: max,
        onChanged: onChanged,
      ),
    ],
  );
}

class ColorDialog extends StatefulWidget {
  const ColorDialog({required this.initial, super.key});
  final int initial;
  @override
  State<ColorDialog> createState() => _ColorDialogState();
}

class _ColorDialogState extends State<ColorDialog> {
  late double hue = HSVColor.fromColor(Color(widget.initial)).hue;
  @override
  Widget build(BuildContext context) => AlertDialog(
    title: const Text('Choose color'),
    content: SizedBox(
      width: 280,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            height: 54,
            decoration: BoxDecoration(
              color: HSVColor.fromAHSV(1, hue, .65, .9).toColor(),
              borderRadius: BorderRadius.circular(10),
            ),
          ),
          Slider(
            value: hue,
            min: 0,
            max: 359,
            onChanged: (v) => setState(() => hue = v),
          ),
        ],
      ),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('Cancel'),
      ),
      FilledButton(
        onPressed: () => Navigator.pop(
          context,
          HSVColor.fromAHSV(1, hue, .65, .9).toColor().toARGB32(),
        ),
        child: const Text('Use'),
      ),
    ],
  );
}

class CircularPreview extends StatefulWidget {
  const CircularPreview({
    required this.appearance,
    required this.wifiState,
    this.wallpaper,
    super.key,
  });
  final Appearance appearance;
  final WifiPreviewState wifiState;
  final Uint8List? wallpaper;
  @override
  State<CircularPreview> createState() => _CircularPreviewState();
}

class _CircularPreviewState extends State<CircularPreview> {
  ui.Image? image;
  @override
  void initState() {
    super.initState();
    _decode();
  }

  @override
  void didUpdateWidget(covariant CircularPreview oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.wallpaper != widget.wallpaper) _decode();
  }

  void _decode() {
    final data = widget.wallpaper;
    if (data == null) {
      image?.dispose();
      image = null;
      return;
    }
    final rgba = Uint8List(240 * 240 * 4);
    for (var i = 0; i < 240 * 240; i++) {
      final v = (data[i * 2] << 8) | data[i * 2 + 1];
      rgba[i * 4] = (v >> 11 & 31) * 255 ~/ 31;
      rgba[i * 4 + 1] = (v >> 5 & 63) * 255 ~/ 63;
      rgba[i * 4 + 2] = (v & 31) * 255 ~/ 31;
      rgba[i * 4 + 3] = 255;
    }
    ui.decodeImageFromPixels(rgba, 240, 240, ui.PixelFormat.rgba8888, (
      decoded,
    ) {
      if (!mounted) {
        decoded.dispose();
        return;
      }
      setState(() {
        image?.dispose();
        image = decoded;
      });
    });
  }

  @override
  void dispose() {
    image?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AspectRatio(
    aspectRatio: 1,
    child: Padding(
      padding: const EdgeInsets.all(24),
      child: ClipOval(
        child: CustomPaint(
          painter: PreviewPainter(widget.appearance, image, widget.wifiState),
          child: const SizedBox.expand(),
        ),
      ),
    ),
  );
}

class PreviewPainter extends CustomPainter {
  PreviewPainter(this.a, this.image, this.wifiState);
  final Appearance a;
  final ui.Image? image;
  final WifiPreviewState wifiState;
  @override
  void paint(Canvas canvas, Size size) {
    final rect = Offset.zero & size;
    canvas.drawRect(rect, Paint()..color = const Color(0xff171923));
    if (image != null) {
      canvas.drawImageRect(
        image!,
        Rect.fromLTWH(0, 0, image!.width.toDouble(), image!.height.toDouble()),
        rect,
        Paint(),
      );
    }
    final scale = size.width / 240;
    void draw(String text, int x, int baseline, int px, int color) {
      final p = TextPainter(
        text: TextSpan(
          text: text,
          style: TextStyle(
            fontSize: px * scale,
            color: Color(color),
            fontFamily: 'monospace',
            fontWeight: FontWeight.w600,
          ),
        ),
        textDirection: TextDirection.ltr,
      )..layout();
      p.paint(
        canvas,
        Offset(
          (x - p.width / (2 * scale)) * scale,
          (baseline * scale) - p.height * .75,
        ),
      );
    }

    draw(
      a.clock24Hour ? '13:34' : '01:34 PM',
      a.clockX,
      a.clockY,
      a.clockSize,
      a.clockColor,
    );
    final previewDate = switch (a.dateFormat) {
      '%d/%m/%Y' => '21/12/2026',
      '%m/%d/%Y' => '12/21/2026',
      '%d.%m.%Y' => '21.12.2026',
      '%b %d, %Y' => 'Dec 21, 2026',
      '%d %b %Y' => '21 Dec 2026',
      '%A, %B %d' => 'Monday, December 21',
      '%a %d %b' => 'Mon 21 Dec',
      _ => '2026-12-21',
    };
    draw(previewDate, a.dateX, a.dateY, a.dateSize, a.dateColor);
    final bar = Rect.fromLTWH(
      size.width * .12,
      size.height * .08,
      size.width * .76,
      size.height * .12,
    );
    final cellW = bar.width / 3;
    for (var i = 0; i < 3; i++) {
      final r = Rect.fromLTWH(bar.left + cellW * i, bar.top, cellW, bar.height);
      canvas.drawRRect(
        RRect.fromRectAndRadius(r, const Radius.circular(5 * 1.0)),
        Paint()..color = const Color(0xcc171923),
      );
      final label = [
        'DEVICE',
        wifiState.label.toUpperCase(),
        wifiState == WifiPreviewState.connected ? 'SYNCED' : 'WAIT',
      ];
      final tp = TextPainter(
        text: TextSpan(
          text: label[i],
          style: TextStyle(
            fontSize: size.width * .026,
            color: const Color(0xffcdd6f4),
            fontWeight: FontWeight.w600,
          ),
        ),
        textDirection: TextDirection.ltr,
      )..layout(maxWidth: cellW - 4);
      tp.paint(
        canvas,
        Offset(r.center.dx - tp.width / 2, r.bottom - tp.height - 2),
      );
      if (i == 0 || i == 1) {
        final codepoint = i == 0 ? connection : wifiState.codepoint;
        final icon = TextPainter(
          text: TextSpan(
            text: String.fromCharCode(codepoint),
            style: TextStyle(
              fontFamily: 'FantasqueNerd',
              fontSize: size.width * .045,
              color: Color(wifiState.color),
            ),
          ),
          textDirection: TextDirection.ltr,
        )..layout();
        icon.paint(canvas, Offset(r.center.dx - icon.width / 2, r.top + 1));
      }
    }
  }

  @override
  bool shouldRepaint(covariant PreviewPainter old) => true;
}

enum WifiPreviewState {
  connected('Connected', wifiSync, 0xffa6e3a1),
  disconnected('Disconnected', wifiAlert, 0xfff38ba8),
  configuring('Configuring', wifiCog, 0xfff9e2af);

  const WifiPreviewState(this.label, this.codepoint, this.color);
  final String label;
  final int codepoint;
  final int color;
}
