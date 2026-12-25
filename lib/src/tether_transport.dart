import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:flutter_libserialport/flutter_libserialport.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:usb_serial/usb_serial.dart';

import 'serial_protocol.dart';

class TetherDeviceIdentity {
  const TetherDeviceIdentity({
    required this.deviceId,
    required this.fingerprint,
    required this.metadata,
  });

  final String deviceId;
  final String fingerprint;
  final Map<String, dynamic> metadata;

  factory TetherDeviceIdentity.fromJson(Map<String, dynamic> json) {
    final id = json['device_id'];
    final fingerprint = json['tls_fingerprint_sha256'];
    if (id is! String ||
        !RegExp(r'^[0-9a-fA-F]{12}$').hasMatch(id) ||
        fingerprint is! String ||
        !RegExp(r'^[0-9a-fA-F]{64}$').hasMatch(fingerprint)) {
      throw const FormatException('Device identity or TLS pin is invalid');
    }
    return TetherDeviceIdentity(
      deviceId: id.toLowerCase(),
      fingerprint: fingerprint.toLowerCase(),
      metadata: Map<String, dynamic>.unmodifiable(json),
    );
  }
}

class TetherUsbConnection {
  TetherUsbConnection._(this._backend) {
    _subscription = _backend.input.listen(
      _receive,
      onError: (Object error, StackTrace stack) => _disconnect(error),
      onDone: () => _disconnect(StateError('USB serial disconnected')),
    );
  }

  final _UsbBackend _backend;
  late final StreamSubscription<Uint8List> _subscription;
  final _lines = StreamController<String>.broadcast();
  final List<int> _input = [];
  SerialProtocol? _protocol;
  bool _closed = false;
  Future<void> _writeQueue = Future<void>.value();
  Future<String?> Function(SerialSecretPrompt prompt)? secretInputHandler;

  static Future<List<String>> availablePorts() async {
    if (Platform.isAndroid) {
      final devices = await UsbSerial.listDevices();
      return devices
          .where((device) => device.deviceId != null)
          .map((device) => 'android:${device.deviceId}')
          .toList(growable: false);
    }
    return SerialPort.availablePorts;
  }

  static Future<TetherUsbConnection> open(String address) async {
    if (Platform.isAndroid) {
      if (!address.startsWith('android:')) {
        throw ArgumentError.value(address, 'address');
      }
      final deviceId = int.tryParse(address.substring('android:'.length));
      if (deviceId == null) throw ArgumentError.value(address, 'address');
      final port = await UsbSerial.createFromDeviceId(deviceId);
      if (port == null || !await port.open()) {
        await port?.close();
        throw StateError('Could not open Android USB serial device $deviceId');
      }
      try {
        await port.setPortParameters(
          115200,
          UsbPort.DATABITS_8,
          UsbPort.STOPBITS_1,
          UsbPort.PARITY_NONE,
        );
        await port.setFlowControl(UsbPort.FLOW_CONTROL_OFF);
        final stream = port.inputStream;
        if (stream == null) {
          throw StateError('Android USB serial stream is unavailable');
        }
        return TetherUsbConnection._(
          _UsbBackend(stream, (bytes) => port.write(bytes), () async {
            await port.close();
          }),
        );
      } catch (_) {
        await port.close();
        rethrow;
      }
    }
    final port = SerialPort(address);
    if (!port.openReadWrite()) {
      port.dispose();
      throw StateError('Could not open USB serial port $address');
    }
    try {
      final config = SerialPortConfig()
        ..baudRate = 115200
        ..bits = 8
        ..parity = SerialPortParity.none
        ..stopBits = 1
        ..xonXoff = SerialPortXonXoff.disabled;
      config.setFlowControl(SerialPortFlowControl.none);
      port.config = config;
      final reader = SerialPortReader(port, timeout: 100);
      return TetherUsbConnection._(
        _UsbBackend(
          reader.stream,
          (bytes) async {
            if (port.write(bytes) != bytes.length) {
              throw StateError('Incomplete USB serial write');
            }
          },
          () async {
            reader.close();
            port.close();
            port.dispose();
          },
        ),
      );
    } catch (_) {
      port.close();
      port.dispose();
      rethrow;
    }
  }

  Future<TetherDeviceIdentity> identify() async {
    _writeText('device\n');
    final message = await _readJson(
      (value) => value.containsKey('device_id'),
      const Duration(seconds: 5),
    );
    return TetherDeviceIdentity.fromJson(message);
  }

  Future<String> readPairingToken() async {
    _writeText('tether-token\n');
    final message = await _readJson(
      (value) => value['type'] == 'tether-token',
      const Duration(seconds: 5),
    );
    final token = message['token'];
    if (token is! String || !RegExp(r'^[0-9a-f]{32}$').hasMatch(token)) {
      throw const FormatException('Device returned an invalid pairing token');
    }
    return token;
  }

  Future<void> authenticate(String deviceId, String token) async {
    final ready = Completer<Map<String, dynamic>>();
    final protocol = SerialProtocol(
      (line) => _writeText(line),
      onPrompt: (prompt) =>
          secretInputHandler?.call(prompt) ?? Future<String?>.value(null),
      onReady: (message) {
        if (!ready.isCompleted) ready.complete(message);
      },
      onError: (message) {
        if (!ready.isCompleted) {
          ready.completeError(
            StateError(message['error'] as String? ?? 'USB pairing rejected'),
          );
        }
      },
    );
    _protocol = protocol;
    protocol.hello(deviceId, token);
    final response = await ready.future.timeout(const Duration(seconds: 5));
    if (response['device_id'] != deviceId ||
        response['protocol_version'] != 1) {
      throw const FormatException('USB Tether identity mismatch');
    }
  }

  Future<String> command(
    String line, {
    Future<String?> Function(SerialSecretPrompt prompt)? onPrompt,
  }) {
    final protocol = _protocol;
    if (protocol == null) throw StateError('USB Tether is not paired');
    return protocol.command(line, onPrompt: onPrompt);
  }

  Future<Map<String, dynamic>> _readJson(
    bool Function(Map<String, dynamic>) accepts,
    Duration timeout,
  ) async {
    await for (final line in _lines.stream.timeout(timeout)) {
      if (!line.startsWith('{')) continue;
      try {
        final value = jsonDecode(line);
        if (value is Map<String, dynamic> && accepts(value)) return value;
      } on FormatException {
        // Boot/debug output on the console is not part of the pairing response.
      }
    }
    throw TimeoutException('Timed out waiting for the USB device', timeout);
  }

  void _writeText(String text) {
    if (_closed) throw StateError('USB serial connection is closed');
    final bytes = Uint8List.fromList(utf8.encode(text));
    _writeQueue = _writeQueue
        .then((_) => _backend.write(bytes))
        .catchError((Object error) => _disconnect(error));
  }

  void _receive(Uint8List bytes) {
    for (final byte in bytes) {
      if (byte == 0x0a) {
        final line = utf8.decode(_input, allowMalformed: true).trim();
        _input.clear();
        if (line.isEmpty) continue;
        _lines.add(line);
        if (line.startsWith('{')) _protocol?.addData('$line\n');
      } else if (_input.length < 16384) {
        _input.add(byte);
      } else {
        _input.clear();
      }
    }
  }

  void _disconnect(Object error) {
    _protocol?.disconnected();
    if (!_lines.isClosed) _lines.close();
  }

  Future<void> close() async {
    if (_closed) return;
    _closed = true;
    await _subscription.cancel();
    await _backend.close();
    await _lines.close();
  }
}

class _UsbBackend {
  const _UsbBackend(this.input, this.write, this.close);

  final Stream<Uint8List> input;
  final Future<void> Function(Uint8List) write;
  final Future<void> Function() close;
}

class TetherWebSocketConnection {
  TetherWebSocketConnection._(this._socket, this._client) {
    _subscription = _socket.listen(
      _receive,
      onError: (Object error, StackTrace stack) => _disconnect(error),
      onDone: () => _disconnect(StateError('Tether disconnected')),
    );
  }

  final WebSocket _socket;
  final HttpClient _client;
  late final StreamSubscription<dynamic> _subscription;
  final _ready = Completer<Map<String, dynamic>>();
  final _protocolReady = Completer<void>();
  SerialProtocol? _protocol;
  bool _closed = false;

  static Future<TetherWebSocketConnection> connect({
    required String host,
    int port = 443,
    required String deviceId,
    required String expectedFingerprint,
    required String pairingToken,
    void Function(int received, int total)? onProgress,
    Future<String?> Function(SerialSecretPrompt prompt)? onPrompt,
  }) async {
    final expected = expectedFingerprint.toLowerCase();
    if (!RegExp(r'^[0-9a-f]{64}$').hasMatch(expected)) {
      throw ArgumentError.value(expectedFingerprint, 'expectedFingerprint');
    }
    final client = HttpClient(context: SecurityContext(withTrustedRoots: false))
      ..connectionTimeout = const Duration(seconds: 8);
    client.badCertificateCallback = (certificate, _, _) =>
        sha256.convert(certificate.der).toString() == expected;
    var transferred = false;
    try {
      final socket = await WebSocket.connect(
        Uri(
          scheme: 'wss',
          host: host,
          port: port,
          path: '/api/v1/serial',
        ).toString(),
        customClient: client,
      ).timeout(const Duration(seconds: 10));
      final connection = TetherWebSocketConnection._(socket, client);
      final protocol = SerialProtocol(
        (line) => socket.add(line.trimRight()),
        onProgress: onProgress,
        onPrompt: onPrompt,
      );
      connection._protocol = protocol;
      protocol.hello(deviceId, pairingToken);
      final ready = await connection._ready.future.timeout(
        const Duration(seconds: 5),
      );
      if (ready['device_id'] != deviceId || ready['protocol_version'] != 1) {
        await connection.close();
        throw const FormatException('WSS Tether identity mismatch');
      }
      connection._protocolReady.complete();
      transferred = true;
      return connection;
    } finally {
      if (!transferred) client.close(force: true);
    }
  }

  Future<String> command(
    String line, {
    Future<String?> Function(SerialSecretPrompt prompt)? onPrompt,
  }) async {
    if (_closed) throw StateError('WSS connection is closed');
    await _protocolReady.future;
    final protocol = _protocol!;
    return protocol.command(line, onPrompt: onPrompt);
  }

  void _receive(dynamic data) {
    final text = data is String ? data : utf8.decode(data as List<int>);
    try {
      final message = jsonDecode(text);
      if (message is Map<String, dynamic> && message['type'] == 'ready') {
        if (!_ready.isCompleted) _ready.complete(message);
        return;
      }
    } on FormatException {
      _disconnect(const FormatException('Invalid Tether websocket message'));
      return;
    }
    _protocol?.addData('$text\n');
  }

  void _disconnect(Object error) {
    _protocol?.disconnected();
    if (!_ready.isCompleted) _ready.completeError(error);
    if (!_protocolReady.isCompleted) _protocolReady.completeError(error);
  }

  Future<void> close() async {
    if (_closed) return;
    _closed = true;
    await _subscription.cancel();
    await _socket.close();
    _client.close(force: true);
  }
}

class TetherPairingCredentials {
  const TetherPairingCredentials(this.deviceId, this.fingerprint, this.token);

  final String deviceId;
  final String fingerprint;
  final String token;
}

class TetherPairingStore {
  static const FlutterSecureStorage _storage = FlutterSecureStorage();
  static const String _prefix = 'espos.tether.v1.';

  Future<void> save(TetherDeviceIdentity identity, String token) async {
    if (!RegExp(r'^[0-9a-f]{32}$').hasMatch(token)) {
      throw const FormatException('Invalid pairing token');
    }
    await _storage.write(
      key: '$_prefix${identity.deviceId}.fingerprint',
      value: identity.fingerprint,
    );
    await _storage.write(
      key: '$_prefix${identity.deviceId}.token',
      value: token,
    );
  }

  Future<List<TetherPairingCredentials>> loadAll() async {
    final values = await _storage.readAll();
    final results = <TetherPairingCredentials>[];
    for (final entry in values.entries) {
      if (!entry.key.startsWith(_prefix) || !entry.key.endsWith('.token')) {
        continue;
      }
      final id = entry.key.substring(
        _prefix.length,
        entry.key.length - '.token'.length,
      );
      final fingerprint = values['$_prefix$id.fingerprint'];
      final token = entry.value;
      if (RegExp(r'^[0-9a-f]{12}$').hasMatch(id) &&
          fingerprint != null &&
          RegExp(r'^[0-9a-f]{64}$').hasMatch(fingerprint) &&
          RegExp(r'^[0-9a-f]{32}$').hasMatch(token)) {
        results.add(TetherPairingCredentials(id, fingerprint, token));
      }
    }
    return results;
  }

  Future<void> remove(String deviceId) async {
    await _storage.delete(key: '$_prefix$deviceId.token');
    await _storage.delete(key: '$_prefix$deviceId.fingerprint');
  }
}
