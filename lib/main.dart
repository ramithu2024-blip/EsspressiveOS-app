import 'dart:async';
import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:file_selector/file_selector.dart';
// ignore: deprecated_member_use
import 'package:flutter/material.dart';

import 'src/appearance.dart';
import 'src/backup_recovery.dart';
import 'src/bmf.dart';
import 'src/runtime_config_actions.dart';
import 'src/runtime_config_console.dart';
import 'src/serial_protocol.dart';
import 'src/setup_wizard.dart';
import 'src/tether_transport.dart';
import 'src/theme_manager.dart';
import 'src/wallpaper.dart';

void main() => runApp(const CompanionApp());

class CompanionApp extends StatelessWidget {
  const CompanionApp({super.key});
  @override
  Widget build(BuildContext context) => MaterialApp(
    title: 'EspOS Tether',
    theme: ThemeData(
      colorScheme: ColorScheme.fromSeed(
        seedColor: const Color(0xff8bd5ca),
        brightness: Brightness.dark,
        surface: const Color(0xff11151d),
      ),
      brightness: Brightness.dark,
      useMaterial3: true,
      scaffoldBackgroundColor: const Color(0xff0b0e14),
      cardTheme: CardThemeData(
        color: const Color(0xff121720),
        elevation: 0,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(16),
          side: const BorderSide(color: Color(0xff252d3a)),
        ),
      ),
      inputDecorationTheme: InputDecorationTheme(
        filled: true,
        fillColor: const Color(0xff0d1118),
        border: OutlineInputBorder(borderRadius: BorderRadius.circular(12)),
      ),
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
  final otaManifest = TextEditingController();
  final assetHost = TextEditingController(
    text: 'https://raw.githubusercontent.com/ramithu2024-blip/EsspressiveOS-assets/main',
  );
  Uint8List? wallpaper;
  String status = 'Ready · assets are generated locally';
  Map<String, dynamic>? deviceInfo;
  final pairingStore = TetherPairingStore();
  List<String> serialPorts = [];
  List<TetherPairingCredentials> pairings = [];
  TetherPairingCredentials? selectedPairing;
  String? selectedSerialPort;
  TetherUsbConnection? usbConnection;
  TetherWebSocketConnection? wifiConnection;
  bool busy = false;
  WifiPreviewState wifiState = WifiPreviewState.secured;
  bool companionConnected = false;
  double? otaProgress;

  RuntimeConfigActions? get _runtimeActions {
    final usb = usbConnection;
    if (usb != null) return TetherRuntimeConfigActions(usb.command);
    final wifi = wifiConnection;
    if (wifi != null) return TetherRuntimeConfigActions(wifi.command);
    return null;
  }

  Future<String?> _requestSecret(SerialSecretPrompt prompt) =>
      showRuntimeSecretDialog(
        context,
        RuntimeSecretPrompt(
          id: prompt.id,
          field: prompt.field,
          maxBytes: prompt.maxBytes,
          confirm: prompt.confirm,
          isConfirmation: prompt.isConfirmation,
        ),
      );

  void _openRuntimeConfig() {
    final actions = _runtimeActions;
    if (actions == null) {
      setState(
        () => status = 'Connect by paired USB or authenticated WSS first',
      );
      return;
    }
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => RuntimeConfigConsole(actions: actions),
      ),
    );
  }

  void _openThemeManager() {
    final actions = _runtimeActions;
    if (actions == null) {
      setState(
        () => status = 'Connect by paired USB or authenticated WSS first',
      );
      return;
    }
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => ThemeManagerPage(
          actions: actions,
          requestSecret: (prompt) => _requestSecret(
            SerialSecretPrompt(
              id: prompt.id,
              field: prompt.field,
              maxBytes: prompt.maxBytes,
              confirm: prompt.confirm,
              isConfirmation: prompt.isConfirmation,
            ),
          ),
        ),
      ),
    );
  }

  void _openBackupRecovery() {
    final actions = _runtimeActions;
    final id = deviceInfo?['device_id'];
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => BackupRecoveryPage(
          transport: actions != null && id is String
              ? RegistryBackupRecoveryTransport(
                  actions: actions,
                  deviceId: id,
                  requestSecret: (prompt) => _requestSecret(
                    SerialSecretPrompt(
                      id: prompt.id,
                      field: prompt.field,
                      maxBytes: prompt.maxBytes,
                      confirm: prompt.confirm,
                      isConfirmation: prompt.isConfirmation,
                    ),
                  ),
                )
              : const UnavailableBackupRecoveryTransport(),
        ),
      ),
    );
  }

  @override
  void initState() {
    super.initState();
    unawaited(_refreshPorts());
    _loadPairings();
  }

  Future<void> _refreshPorts() async {
    try {
      final ports = await TetherUsbConnection.availablePorts();
      if (!mounted) return;
      setState(() {
        serialPorts = ports;
        if (!ports.contains(selectedSerialPort)) {
          selectedSerialPort = ports.isEmpty ? null : ports.first;
        }
      });
    } catch (error) {
      if (mounted) setState(() => status = 'USB serial unavailable: $error');
    }
  }

  Future<void> _loadPairings() async {
    try {
      final saved = await pairingStore.loadAll();
      if (!mounted) return;
      setState(() {
        pairings = saved;
        selectedPairing = saved.isEmpty ? null : saved.first;
      });
    } catch (error) {
      if (mounted) {
        setState(() => status = 'Could not load saved pairing: $error');
      }
    }
  }

  Future<void> _pairUsb({bool updateBusy = true}) async {
    final address = selectedSerialPort;
    if (address == null) {
      setState(() => status = 'Connect the device by USB and refresh ports');
      return;
    }
    if (updateBusy) setState(() => busy = true);
    TetherUsbConnection? next;
    try {
      next = await TetherUsbConnection.open(address);
      final identity = await next.identify();
      final token = await next.readPairingToken();
      await next.authenticate(identity.deviceId, token);
      await pairingStore.save(identity, token);
      final old = usbConnection;
      usbConnection = next;
      next = null;
      await old?.close();
      await _loadPairings();
      if (host.text.trim().isEmpty &&
          (identity.metadata['ipv4_address'] as String?)?.isNotEmpty == true) {
        host.text = identity.metadata['ipv4_address'] as String;
      }
      setState(() {
        selectedPairing = pairings.firstWhere(
          (pairing) => pairing.deviceId == identity.deviceId,
        );
        deviceInfo = identity.metadata;
        companionConnected = true;
        status = 'Paired over USB · ${identity.deviceId}';
      });
    } catch (error) {
      await next?.close();
      setState(() => status = 'USB pairing failed: $error');
    } finally {
      if (updateBusy && mounted) setState(() => busy = false);
    }
  }

  Future<void> _connectWifi() async {
    final pairing = selectedPairing;
    if (pairing == null) {
      setState(() => status = 'Pair this device over USB before using Wi-Fi');
      return;
    }
    final enteredHost = host.text.trim();
    final uri = Uri.tryParse(
      enteredHost.contains('://') ? enteredHost : 'wss://$enteredHost',
    );
    if (uri == null ||
        !{'https', 'wss'}.contains(uri.scheme) ||
        uri.host.isEmpty ||
        uri.userInfo.isNotEmpty) {
      setState(() => status = 'Enter a device host or HTTPS/WSS address');
      return;
    }
    setState(() => busy = true);
    TetherWebSocketConnection? next;
    try {
      next = await TetherWebSocketConnection.connect(
        host: uri.host,
        port: uri.hasPort ? uri.port : 443,
        deviceId: pairing.deviceId,
        expectedFingerprint: pairing.fingerprint,
        pairingToken: pairing.token,
        onProgress: (received, total) {
          if (!mounted) return;
          setState(() {
            otaProgress = received / total;
            status = 'Firmware update · ${(100 * received / total).round()}%';
          });
        },
      );
      final old = wifiConnection;
      wifiConnection = next;
      next = null;
      await old?.close();
      final result = await wifiConnection!.command('status');
      setState(() {
        companionConnected = true;
        deviceInfo = {
          'device_id': pairing.deviceId,
          'firmware_version': 'paired device',
          'hardware_profile': 'EspOS',
        };
        status = 'Authenticated WSS over Wi-Fi · $result';
      });
    } catch (error) {
      await next?.close();
      setState(() => status = 'Wi-Fi Tether connection failed: $error');
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> _disconnectTether() async {
    final usb = usbConnection;
    final wifi = wifiConnection;
    usbConnection = null;
    wifiConnection = null;
    await usb?.close();
    await wifi?.close();
    if (mounted) {
      setState(() {
        companionConnected = false;
        status = 'Tether disconnected';
      });
    }
  }

  Future<void> _installOta() async {
    final connection = wifiConnection;
    final url = Uri.tryParse(otaManifest.text.trim());
    if (connection == null) {
      setState(
        () => status = 'Connect to the device over authenticated Wi-Fi first',
      );
      return;
    }
    if (url == null || url.scheme != 'https' || url.host.isEmpty) {
      setState(() => status = 'Enter a valid HTTPS signed-manifest URL');
      return;
    }
    setState(() {
      busy = true;
      otaProgress = 0;
      status = 'Authorizing firmware update…';
    });
    try {
      final auth = await connection.command(
        'auth --prompt',
        onPrompt: _requestSecret,
      );
      if (auth.startsWith('ERROR\t')) {
        throw StateError(auth);
      }
      setState(() => status = 'Signed OTA starting…');
      final result = await connection.command('ota ${url.toString()}');
      if (!mounted) return;
      setState(() {
        otaProgress = 1;
        status = '$result Reconnecting after device reboot…';
      });
    } catch (error) {
      if (!mounted) return;
      setState(() {
        otaProgress = null;
        status = 'Firmware update failed safely: $error';
      });
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  @override
  void dispose() {
    unawaited(usbConnection?.close());
    unawaited(wifiConnection?.close());
    host.dispose();
    otaManifest.dispose();
    assetHost.dispose();
    super.dispose();
  }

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
      final files = await buildAssets(
        appearance,
        wallpaper,
        assetBaseUrl: assetHost.text,
      );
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

  Future<void> _configureDevice(SetupCredentials credentials) async {
    final ssid = credentials.ssid;
    if (selectedSerialPort == null) {
      throw StateError('Connect the device by USB and refresh ports');
    }
    setState(() => busy = true);
    try {
      if (usbConnection == null) {
        await _pairUsb(updateBusy: false);
        if (usbConnection == null) {
          throw StateError('Could not pair with the device over USB');
        }
      }
      final connection = usbConnection!;
      final passwordSetup = await connection.command(
        'set-edit-password --prompt',
        onPrompt: _requestSecret,
      );
      final passwordAlreadySet = passwordSetup.toLowerCase().contains(
        'already exists',
      );
      if (passwordSetup.startsWith('ERROR\t') && !passwordAlreadySet) {
        throw StateError(passwordSetup.trim());
      }
      final authorization = await connection.command(
        'auth --prompt',
        onPrompt: _requestSecret,
      );
      if (authorization.startsWith('ERROR\t')) {
        throw StateError(authorization.trim());
      }
      final actions = TetherRuntimeConfigActions(connection.command);
      final configuredSsid = await actions.set(
        'wifi.ssid',
        ssid,
        persist: true,
      );
      if (configuredSsid.output.startsWith('ERROR\t')) {
        throw StateError(configuredSsid.output);
      }
      final configuredWifi = await actions.setSecret(
        'wifi.password',
        persist: true,
        requestSecret: (prompt) => _requestSecret(
          SerialSecretPrompt(
            id: prompt.id,
            field: prompt.field,
            maxBytes: prompt.maxBytes,
            confirm: prompt.confirm,
          ),
        ),
      );
      if (configuredWifi.output.startsWith('ERROR\t')) {
        throw StateError(configuredWifi.output);
      }
      final timezone = await actions.set(
        'timezone',
        appearance.timezone,
        persist: true,
      );
      if (timezone.output.startsWith('ERROR\t')) {
        throw StateError(timezone.output);
      }
      setState(() {
        status =
            'Setup saved securely on the device. It is connecting to "$ssid"; '
            'connect Tether over Wi-Fi when the device is online.';
        host.text = deviceInfo?['ipv4_address'] as String? ?? host.text;
      });
    } catch (error) {
      if (mounted) setState(() => status = 'Device setup failed: $error');
      rethrow;
    } finally {
      if (mounted) {
        setState(() => busy = false);
      }
    }
  }

  Future<void> _showSetupWizard() async {
    await showDialog<void>(
      context: context,
      barrierDismissible: !busy,
      builder: (context) => StatefulBuilder(
        builder: (context, refresh) => SetupWizard(
          ports: serialPorts,
          selectedPort: selectedSerialPort,
          onPortChanged: (port) {
            setState(() => selectedSerialPort = port);
            refresh(() {});
          },
          onRefreshPorts: () async {
            await _refreshPorts();
            refresh(() {});
          },
          onSubmit: _configureDevice,
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(
      title: const Text('EspOS Tether'),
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
          padding: const EdgeInsets.fromLTRB(20, 20, 20, 28),
          children: [
            const Text(
              'Device appearance',
              style: TextStyle(fontSize: 24, fontWeight: FontWeight.w700),
            ),
            const SizedBox(height: 4),
            Text(
              'Tune the clock face and preview status icons',
              style: TextStyle(color: Theme.of(context).colorScheme.outline),
            ),
            const SizedBox(height: 20),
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
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text('Companion connectivity'),
              subtitle: const Text('Simulator only · no device connection'),
              value: companionConnected,
              onChanged: (value) => setState(() => companionConnected = value),
            ),
            const Text('Status icons · preview-only controls'),
            _statusColor('Wi-Fi icon colour', true),
            _slider(
              'Wi-Fi glyph size',
              appearance.statusWifiSize.toDouble(),
              24,
              64,
              (v) => setState(() => appearance.statusWifiSize = v.round()),
              '${appearance.statusWifiSize}px font raster',
            ),
            _slider(
              'Wi-Fi icon centre X',
              appearance.statusWifiX.toDouble(),
              0,
              239,
              (v) => setState(() => appearance.statusWifiX = v.round()),
              '${appearance.statusWifiX}',
            ),
            _slider(
              'Wi-Fi icon centre Y',
              appearance.statusWifiY.toDouble(),
              0,
              239,
              (v) => setState(() => appearance.statusWifiY = v.round()),
              '${appearance.statusWifiY}',
            ),
            _statusColor('Companion icon colour', false),
            _slider(
              'Companion glyph size',
              appearance.statusCompanionSize.toDouble(),
              24,
              64,
              (v) => setState(() => appearance.statusCompanionSize = v.round()),
              '${appearance.statusCompanionSize}px font raster',
            ),
            _slider(
              'Companion icon centre X',
              appearance.statusCompanionX.toDouble(),
              0,
              239,
              (v) => setState(() => appearance.statusCompanionX = v.round()),
              '${appearance.statusCompanionX}',
            ),
            _slider(
              'Companion icon centre Y',
              appearance.statusCompanionY.toDouble(),
              0,
              239,
              (v) => setState(() => appearance.statusCompanionY = v.round()),
              '${appearance.statusCompanionY}',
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
              'Secure device connection',
              style: TextStyle(fontSize: 18, fontWeight: FontWeight.w600),
            ),
            Card(
              child: ListTile(
                leading: const Icon(Icons.devices_other),
                title: const Text('EspOS Tether · 0.2.0-alpha'),
                subtitle: Text(
                  deviceInfo == null
                      ? 'Not connected · pair over USB first'
                      : 'Firmware ${deviceInfo!['firmware_version'] ?? 'unknown'} · '
                            '${deviceInfo!['hardware_profile'] ?? 'unknown'} · '
                            'ID ${deviceInfo!['device_id'] ?? 'unknown'}',
                ),
              ),
            ),
            TextField(
              controller: assetHost,
              decoration: const InputDecoration(
                labelText: 'HTTPS asset base URL',
                helperText: 'Any HTTPS host serving the exported files',
              ),
            ),
            const SizedBox(height: 8),
            TextField(
              controller: host,
              decoration: const InputDecoration(
                labelText: 'Device host or address',
                hintText: '192.168.1.50',
              ),
            ),
            if (serialPorts.isNotEmpty)
              DropdownButtonFormField<String>(
                initialValue: selectedSerialPort,
                decoration: const InputDecoration(labelText: 'USB serial port'),
                items: serialPorts
                    .map(
                      (port) =>
                          DropdownMenuItem(value: port, child: Text(port)),
                    )
                    .toList(),
                onChanged: (port) => setState(() => selectedSerialPort = port),
              ),
            TextButton.icon(
              onPressed: busy ? null : _refreshPorts,
              icon: const Icon(Icons.refresh),
              label: const Text('Refresh USB devices'),
            ),
            OutlinedButton.icon(
              onPressed: busy ? null : _showSetupWizard,
              icon: const Icon(Icons.install_mobile),
              label: const Text('First-time setup wizard · USB only'),
            ),
            if (pairings.isNotEmpty)
              DropdownButtonFormField<TetherPairingCredentials>(
                initialValue: selectedPairing,
                decoration: const InputDecoration(labelText: 'Paired device'),
                items: pairings
                    .map(
                      (pairing) => DropdownMenuItem(
                        value: pairing,
                        child: Text(pairing.deviceId),
                      ),
                    )
                    .toList(),
                onChanged: (pairing) =>
                    setState(() => selectedPairing = pairing),
              ),
            OutlinedButton.icon(
              onPressed: busy ? null : _pairUsb,
              icon: const Icon(Icons.usb),
              label: const Text('Pair and connect by USB'),
            ),
            OutlinedButton.icon(
              onPressed: busy ? null : _connectWifi,
              icon: const Icon(Icons.wifi),
              label: const Text('Connect securely over Wi-Fi'),
            ),
            OutlinedButton.icon(
              onPressed: busy || _runtimeActions == null
                  ? null
                  : _openRuntimeConfig,
              icon: const Icon(Icons.tune),
              label: const Text('Runtime settings & terminal'),
            ),
            OutlinedButton.icon(
              onPressed: busy || _runtimeActions == null
                  ? null
                  : _openThemeManager,
              icon: const Icon(Icons.palette_outlined),
              label: const Text('Theme sources'),
            ),
            OutlinedButton.icon(
              onPressed: _openBackupRecovery,
              icon: const Icon(Icons.backup_outlined),
              label: const Text('Backup & recovery'),
            ),
            TextButton.icon(
              onPressed: busy ? null : _disconnectTether,
              icon: const Icon(Icons.link_off),
              label: const Text('Disconnect Tether'),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: otaManifest,
              keyboardType: TextInputType.url,
              decoration: const InputDecoration(
                labelText: 'Signed OTA manifest (HTTPS)',
                helperText: 'Firmware and manifest must be signed for this device build',
              ),
            ),
            FilledButton.icon(
              onPressed: busy ? null : _installOta,
              icon: const Icon(Icons.system_update_alt),
              label: const Text('Install signed firmware'),
            ),
            if (otaProgress != null) ...[
              LinearProgressIndicator(value: otaProgress),
              const SizedBox(height: 6),
            ],
            const SizedBox(height: 8),
            const ListTile(
              contentPadding: EdgeInsets.zero,
              title: Text('Publish appearance settings'),
              subtitle: Text(
                'Not available over the current device protocol. Export assets, '
                'host them over HTTPS, then configure the firmware manifest.',
              ),
            ),
            const ListTile(
              contentPadding: EdgeInsets.zero,
              title: Text('Backup & recovery'),
              subtitle: Text(
                'Blocked: no authenticated device backup or restore endpoint is in the shared contract.',
              ),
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
          ],
        );
        final preview = Center(
          child: Card(
            margin: const EdgeInsets.all(24),
            child: Padding(
              padding: const EdgeInsets.all(12),
              child: CircularPreview(
                appearance: appearance,
                wallpaper: wallpaper,
                wifiState: wifiState,
                companionConnected: companionConnected,
              ),
            ),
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
  Widget _statusColor(String label, bool wifi) => ListTile(
    contentPadding: EdgeInsets.zero,
    title: Text(label),
    trailing: Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Container(
          width: 22,
          height: 22,
          decoration: BoxDecoration(
            color: Color(
              wifi
                  ? appearance.statusWifiColor
                  : appearance.statusCompanionColor,
            ),
            shape: BoxShape.circle,
          ),
        ),
        const SizedBox(width: 8),
        IconButton(
          onPressed: () async {
            final c = await showDialog<int>(
              context: context,
              builder: (_) => ColorDialog(
                initial: wifi
                    ? appearance.statusWifiColor
                    : appearance.statusCompanionColor,
              ),
            );
            if (c != null) {
              setState(
                () => wifi
                    ? appearance.statusWifiColor = c
                    : appearance.statusCompanionColor = c,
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
    required this.companionConnected,
    this.wallpaper,
    super.key,
  });
  final Appearance appearance;
  final WifiPreviewState wifiState;
  final bool companionConnected;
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
          painter: PreviewPainter(
            widget.appearance,
            image,
            widget.wifiState,
            widget.companionConnected,
          ),
          child: const SizedBox.expand(),
        ),
      ),
    ),
  );
}

class PreviewPainter extends CustomPainter {
  PreviewPainter(this.a, this.image, this.wifiState, this.companionConnected);
  final Appearance a;
  final ui.Image? image;
  final WifiPreviewState wifiState;
  final bool companionConnected;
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
    void drawStatusIcon(int codepoint, int x, int y, int px, int color) {
      final icon = TextPainter(
        text: TextSpan(
          text: String.fromCharCode(codepoint),
          style: TextStyle(
            fontFamily: 'FantasqueNerd',
            fontSize: px * scale,
            fontWeight: FontWeight.w700,
            color: Color(color),
          ),
        ),
        textDirection: TextDirection.ltr,
      )..layout();
      icon.paint(
        canvas,
        Offset(x * scale - icon.width / 2, y * scale - icon.height / 2),
      );
    }

    drawStatusIcon(
      wifiState.codepoint,
      a.statusWifiX,
      a.statusWifiY,
      a.statusWifiSize,
      a.statusWifiColor,
    );
    if (companionConnected) {
      drawStatusIcon(
        connection,
        a.statusCompanionX,
        a.statusCompanionY,
        a.statusCompanionSize,
        a.statusCompanionColor,
      );
    }
  }

  @override
  bool shouldRepaint(covariant PreviewPainter old) => true;
}

enum WifiPreviewState {
  connecting('Connecting', wifiSync),
  secured('Connected · secured', wifiLock),
  open('Connected · open', wifiLockOpen),
  connected('Connected · security unknown', wifi),
  error('Connection error', wifiAlert),
  configuring('Configuration required', wifiCog);

  const WifiPreviewState(this.label, this.codepoint);
  final String label;
  final int codepoint;
}
