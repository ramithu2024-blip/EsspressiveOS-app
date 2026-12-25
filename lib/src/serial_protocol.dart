import 'dart:async';
import 'dart:convert';

/// Newline-delimited protocol shared by USB serial and the WSS shell endpoint.
class SerialProtocol {
  SerialProtocol(
    this.sendLine, {
    this.onOutput,
    this.onDebug,
    this.onReady,
    this.onError,
    this.onProgress,
    this.onPrompt,
    this.secretPromptTimeout = const Duration(seconds: 30),
  });

  final void Function(String line) sendLine;
  final void Function(int id, String data)? onOutput;
  final void Function(String data)? onDebug;
  final void Function(Map<String, dynamic> message)? onReady;
  final void Function(Map<String, dynamic> message)? onError;
  final void Function(int received, int total)? onProgress;
  final Future<String?> Function(SerialSecretPrompt prompt)? onPrompt;
  final Duration secretPromptTimeout;
  final Map<int, Completer<String>> _pending = {};
  final Map<int, Future<String?> Function(SerialSecretPrompt)> _promptHandlers =
      {};
  final Set<int> _confirmPrompts = {};
  int _nextId = 0;
  String _buffer = '';
  int? _activePromptId;
  bool _disconnected = false;

  void hello(String deviceId, String token) =>
      _send({'v': 1, 'type': 'hello', 'device_id': deviceId, 'token': token});

  Future<String> command(
    String line, {
    Future<String?> Function(SerialSecretPrompt prompt)? onPrompt,
  }) {
    final id = ++_nextId;
    final result = Completer<String>();
    _pending[id] = result;
    if (onPrompt != null) _promptHandlers[id] = onPrompt;
    _send({'v': 1, 'type': 'command', 'id': id, 'line': line});
    return result.future;
  }

  void addData(String data) {
    _buffer += data;
    while (_buffer.contains('\n')) {
      final end = _buffer.indexOf('\n');
      final line = _buffer.substring(0, end).trim();
      _buffer = _buffer.substring(end + 1);
      if (line.isEmpty) continue;
      final message = jsonDecode(line) as Map<String, dynamic>;
      if (message['v'] != 1) {
        throw FormatException('Unsupported protocol version');
      }
      switch (message['type']) {
        case 'output':
          final id = message['id'] as int;
          final content = message['data'] as String;
          onOutput?.call(id, content);
          _promptHandlers.remove(id);
          _confirmPrompts.remove(id);
          _pending.remove(id)?.complete(content);
        case 'debug':
          onDebug?.call(message['data'] as String);
        case 'ready':
          onReady?.call(message);
        case 'error':
          onError?.call(message);
        case 'progress':
          final received = message['received'];
          final total = message['total'];
          if (received is int && total is int && total > 0) {
              onProgress?.call(received, total);
            }
        case 'prompt':
          _handlePrompt(message);
      }
    }
  }

  void _handlePrompt(Map<String, dynamic> message) {
    final id = message['id'];
    if (id is! int || !_pending.containsKey(id)) return;
    if (message['kind'] != 'secret' ||
        message['key'] is! String ||
        message['max_bytes'] is! int ||
        (message['max_bytes'] as int) < 0 ||
        message['confirm'] is! bool ||
        _activePromptId != null) {
      _send({'v': 1, 'type': 'cancel', 'id': id});
      return;
    }
    _activePromptId = id;
    final prompt = SerialSecretPrompt(
      id: id,
      field: message['key'] as String,
      maxBytes: message['max_bytes'] as int,
      confirm: message['confirm'] == true,
      isConfirmation:
          _confirmPrompts.contains(id) && message['confirm'] != true,
    );
    unawaited(_answerPrompt(prompt, _promptHandlers[id] ?? onPrompt));
  }

  Future<void> _answerPrompt(
    SerialSecretPrompt prompt,
    Future<String?> Function(SerialSecretPrompt)? handler,
  ) async {
    try {
      final secret = handler == null
          ? null
          : await handler(prompt).timeout(secretPromptTimeout);
      if (_disconnected) return;
      if (secret == null) {
        _send({'v': 1, 'type': 'cancel', 'id': prompt.id});
      } else {
        _send({
          'v': 1,
          'type': 'secret',
          'id': prompt.id,
          'value': secret,
        });
      }
      if (prompt.confirm && secret != null) {
        _confirmPrompts.add(prompt.id);
      }
      if (prompt.isConfirmation) _confirmPrompts.remove(prompt.id);
    } on TimeoutException {
      if (!_disconnected) {
        _send({'v': 1, 'type': 'cancel', 'id': prompt.id});
      }
    } catch (_) {
      if (!_disconnected) {
        _send({'v': 1, 'type': 'cancel', 'id': prompt.id});
      }
    } finally {
      if (_activePromptId == prompt.id) _activePromptId = null;
    }
  }

  void disconnected() {
    _disconnected = true;
    _activePromptId = null;
    for (final pending in _pending.values) {
      if (!pending.isCompleted) {
        pending.completeError(StateError('Transport disconnected'));
      }
    }
    _pending.clear();
    _promptHandlers.clear();
    _confirmPrompts.clear();
  }

  void _send(Map<String, Object?> message) =>
      sendLine('${jsonEncode(message)}\n');
}

class SerialSecretPrompt {
  const SerialSecretPrompt({
    required this.id,
    required this.field,
    required this.maxBytes,
    this.confirm = false,
    this.isConfirmation = false,
  });

  final int id;
  final String field;
  final int maxBytes;
  final bool confirm;
  final bool isConfirmation;
}
