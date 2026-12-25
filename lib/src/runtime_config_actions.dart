import 'runtime_config_codec.dart';
import 'runtime_config_console.dart';
import 'serial_protocol.dart';

typedef RuntimeShellCommand = Future<String> Function(
  String line, {
  Future<String?> Function(SerialSecretPrompt prompt)? onPrompt,
});

/// Thin command adapter for the shared firmware registry. It formats only the
/// published shell grammar; candidate values and policy remain firmware-owned.
class TetherRuntimeConfigActions implements RuntimeConfigActions {
  TetherRuntimeConfigActions(this._command);

  final RuntimeShellCommand _command;
  List<RuntimeConfigField> _fields = const [];

  Future<String> _run(
    String line, {
    RuntimeSecretInput? requestSecret,
  }) => _command(
    line,
    onPrompt: requestSecret == null
        ? null
        : (prompt) => requestSecret(
            RuntimeSecretPrompt(
              id: prompt.id,
              field: prompt.field,
              maxBytes: prompt.maxBytes,
              confirm: prompt.confirm,
              isConfirmation: prompt.isConfirmation,
            ),
          ),
  );

  String _persist(bool persist) => persist ? ' --persist' : '';

  RuntimeConfigField? _field(String key) {
    for (final field in _fields) {
      if (field.key == key) return field;
    }
    return null;
  }

  @override
  Future<List<RuntimeConfigField>> list() async {
    final output = await _run('config list');
    _fields = RuntimeConfigCodec.parseList(output);
    return _fields;
  }

  @override
  Future<RuntimeConfigResult> get(String key) async =>
      RuntimeConfigCodec.parseResult(await _run('config get $key'));

  @override
  Future<RuntimeConfigResult> set(
    String key,
    String value, {
    required bool persist,
  }) async {
    final field = _field(key);
    if (field == null) {
      return RuntimeConfigCodec.parseResult(
        'ERROR\tUNKNOWN_KEY\t$key\tRefresh the registry and retry',
      );
    }
    if (field.unsupported || field.readOnly) {
      return RuntimeConfigCodec.parseResult(
        'ERROR\tUNSUPPORTED_KEY\t$key\tThis field cannot be changed',
      );
    }
    final line =
        'config set $key ${RuntimeConfigCodec.quoteValue(value)}${_persist(persist)}';
    return RuntimeConfigCodec.parseResult(await _run(line));
  }

  @override
  Future<RuntimeConfigResult> setSecret(
    String key, {
    required bool persist,
    required RuntimeSecretInput requestSecret,
  }) async {
    final line = 'config set $key${_persist(persist)}';
    return RuntimeConfigCodec.parseResult(
      await _run(line, requestSecret: requestSecret),
    );
  }

  @override
  Future<RuntimeConfigResult> reset(
    String key, {
    required bool persist,
  }) async => RuntimeConfigCodec.parseResult(
    await _run('config reset $key${_persist(persist)}'),
  );

  @override
  Future<RuntimeConfigResult> resetAll({required bool persist}) async =>
      RuntimeConfigCodec.parseResult(
        await _run('config reset${_persist(persist)}'),
      );

  @override
  Future<RuntimeConfigResult> diff() async =>
      RuntimeConfigCodec.parseResult(await _run('config diff'));

  @override
  Future<RuntimeConfigResult> save() async =>
      RuntimeConfigCodec.parseResult(await _run('config save'));

  @override
  Future<RuntimeConfigResult> terminal(
    String command, {
    required RuntimeSecretInput requestSecret,
  }) async {
    final trimmed = command.trim();
    final words = trimmed.split(RegExp(r'\s+'));
    final adminCommand = words.isNotEmpty &&
        (words.first.toLowerCase() == 'auth' ||
            words.first.toLowerCase() == 'set-edit-password');
    final safeAdminCommand = words.length == 1 ||
        (words.length == 2 && words[1] == '--prompt');
    final passwordSet = RegExp(
      r'^config\s+set\s+wifi\.password(?:\s+(.*))?$',
      caseSensitive: false,
    ).firstMatch(trimmed);
    final passwordTail = passwordSet?.group(1)?.trim();
    final unsafePasswordSet =
        passwordSet != null &&
        passwordTail != null &&
        passwordTail.isNotEmpty &&
        passwordTail != '--persist';
    if ((adminCommand && !safeAdminCommand) ||
        RegExp(r'^wifi-b64(?:\s|$)', caseSensitive: false).hasMatch(trimmed) ||
        unsafePasswordSet) {
      return const RuntimeConfigResult(
        output:
            'ERROR\tSECRET_REQUIRED\t-\tUse the private secret prompt; inline secret commands are blocked',
      );
    }
    final safeCommand = adminCommand && safeAdminCommand
        ? '${words.first.toLowerCase()} --prompt'
        : trimmed;
    return RuntimeConfigResult(
      output: await _run(safeCommand, requestSecret: requestSecret),
    );
  }

  @override
  Future<RuntimeConfigResult> authorize(
    RuntimeSecretInput requestSecret,
  ) async => RuntimeConfigResult(
    output: await _run('auth --prompt', requestSecret: requestSecret),
  );

  Future<RuntimeConfigResult> initializeAdminPassword(
    RuntimeSecretInput requestSecret,
  ) async => RuntimeConfigResult(
    output: await _run(
      'set-edit-password --prompt',
      requestSecret: requestSecret,
    ),
  );
}
