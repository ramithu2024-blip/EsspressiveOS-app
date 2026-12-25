import 'dart:async';

// ignore: deprecated_member_use
import 'package:flutter/material.dart';

/// Parsed UI metadata from `config list`. Firmware owns validation and values.
class RuntimeConfigField {
  const RuntimeConfigField({
    required this.key,
    required this.type,
    required this.readOnly,
    this.sensitive = false,
    this.unsupported = false,
  });

  final String key;
  final String type;
  final bool readOnly;
  final bool sensitive;
  final bool unsupported;
}

class RuntimeConfigResult {
  const RuntimeConfigResult({
    this.output = '',
    this.key,
    this.value,
    this.fieldErrors = const {},
  });

  final String output;
  final String? key;
  final String? value;
  final Map<String, String> fieldErrors;
}

class RuntimeSecretPrompt {
  const RuntimeSecretPrompt({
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

typedef RuntimeSecretInput = Future<String?> Function(
  RuntimeSecretPrompt prompt,
);

Future<String?> showRuntimeSecretDialog(
  BuildContext context,
  RuntimeSecretPrompt prompt,
) => showDialog<String>(
  context: context,
  builder: (_) => _SecretPromptDialog(prompt: prompt),
);

/// App-facing operations only; the adapter maps these to the published shell
/// contract and delegates validation, persistence, and wire framing to firmware.
abstract interface class RuntimeConfigActions {
  Future<List<RuntimeConfigField>> list();
  Future<RuntimeConfigResult> get(String key);
  Future<RuntimeConfigResult> set(
    String key,
    String value, {
    required bool persist,
  });
  Future<RuntimeConfigResult> setSecret(
    String key, {
    required bool persist,
    required RuntimeSecretInput requestSecret,
  });
  Future<RuntimeConfigResult> reset(
    String key, {
    required bool persist,
  });
  Future<RuntimeConfigResult> resetAll({required bool persist});
  Future<RuntimeConfigResult> diff();
  Future<RuntimeConfigResult> save();
  Future<RuntimeConfigResult> terminal(
    String command, {
    required RuntimeSecretInput requestSecret,
  });
  Future<RuntimeConfigResult> authorize(RuntimeSecretInput requestSecret);
}

class RuntimeConfigConsole extends StatefulWidget {
  const RuntimeConfigConsole({super.key, required this.actions});

  final RuntimeConfigActions actions;

  @override
  State<RuntimeConfigConsole> createState() => _RuntimeConfigConsoleState();
}

class _RuntimeConfigConsoleState extends State<RuntimeConfigConsole> {
  final _valueController = TextEditingController();
  final _terminalController = TextEditingController();
  List<RuntimeConfigField> _fields = const [];
  String? _selectedKey;
  Map<String, String> _fieldErrors = const {};
  String _output = '';
  bool _persist = false;
  bool _busy = false;

  RuntimeConfigField? get _selected {
    for (final field in _fields) {
      if (field.key == _selectedKey) return field;
    }
    return null;
  }

  bool get _selectedCanEdit {
    final field = _selected;
    return field != null &&
        !field.readOnly &&
        !field.unsupported;
  }

  @override
  void initState() {
    super.initState();
    _invoke(() async {
      _fields = await widget.actions.list();
      _selectedKey = _fields.isEmpty ? null : _fields.first.key;
      if (_selectedKey case final key?) {
        final result = await widget.actions.get(key);
        _output = result.output;
        _fieldErrors = result.fieldErrors;
        if (result.value != null) _valueController.text = result.value!;
      }
    });
  }

  @override
  void dispose() {
    _valueController.dispose();
    _terminalController.dispose();
    super.dispose();
  }

  Future<void> _invoke(Future<void> Function() action) async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _fieldErrors = const {};
    });
    try {
      await action();
    } catch (error) {
      _output = 'Request failed: $error';
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _result(Future<RuntimeConfigResult> Function() action) =>
      _invoke(() async {
        final result = await action();
        _output = result.output;
        _fieldErrors = result.fieldErrors;
        if (result.key == _selectedKey && result.value != null) {
          _valueController.text = result.value!;
        }
      });

  Future<void> _getSelected(String key) =>
      _result(() => widget.actions.get(key));

  Future<void> _refresh() => _invoke(() async {
    _fields = await widget.actions.list();
    if (!_fields.any((field) => field.key == _selectedKey)) {
      _selectedKey = _fields.isEmpty ? null : _fields.first.key;
    }
    _output = 'Configuration registry refreshed.';
  });

  Future<String?> _requestSecret(RuntimeSecretPrompt prompt) async {
    return showRuntimeSecretDialog(context, prompt);
  }

  Future<void> _authorize() =>
      _result(() => widget.actions.authorize(_requestSecret));

  Future<void> _setSelected() {
    final field = _selected!;
    if (field.type == 'secret') {
      return _result(
        () => widget.actions.setSecret(
          field.key,
          persist: _persist,
          requestSecret: _requestSecret,
        ),
      );
    }
    return _result(
      () => widget.actions.set(
        field.key,
        _valueController.text,
        persist: _persist,
      ),
    );
  }

  Future<void> _runTerminal() async {
    final command = _terminalController.text;
    if (command.trim().isEmpty) return;
    // No local command history; clear the editor before dispatch. If a command
    // requests a secret, the adapter routes the response through its JSON frame.
    _terminalController.clear();
    await _result(
      () => widget.actions.terminal(
        command,
        requestSecret: _requestSecret,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final selected = _selected;
    return Scaffold(
      appBar: AppBar(
        title: const Text('Runtime configuration'),
        actions: [
          IconButton(
            tooltip: 'Refresh config list',
            onPressed: _busy ? null : _refresh,
            icon: const Icon(Icons.refresh),
          ),
          TextButton.icon(
            onPressed: _busy ? null : _authorize,
            icon: const Icon(Icons.lock_open),
            label: const Text('Authorize'),
          ),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.all(20),
        children: [
          const Text(
            'The device registry owns validation and persistence. Secret input is requested privately and never added to command history.',
          ),
          const SizedBox(height: 16),
          DropdownButtonFormField<String>(
            key: ValueKey(_selectedKey),
            initialValue: _selectedKey,
            decoration: const InputDecoration(labelText: 'Configuration field'),
            items: _fields
                .map(
                  (field) => DropdownMenuItem(
                    value: field.key,
                    child: Text(
                      '${field.key} · ${field.type}${field.readOnly ? ' · read-only' : ''}${field.sensitive ? ' · sensitive' : ''}${field.unsupported ? ' · unsupported' : ''}',
                    ),
                  ),
                )
                .toList(),
            onChanged: _busy
                ? null
                : (key) => setState(() {
                    _selectedKey = key;
                    _fieldErrors = const {};
                    _valueController.clear();
                    if (key != null) {
                      WidgetsBinding.instance.addPostFrameCallback(
                        (_) => _getSelected(key),
                      );
                    }
                  }),
          ),
          if (selected?.unsupported == true)
            const ListTile(
              contentPadding: EdgeInsets.zero,
              leading: Icon(Icons.block_outlined),
              title: Text('Unsupported by this firmware'),
              subtitle: Text(
                'This registry entry is visible but cannot be changed on this device.',
              ),
            ),
          const SizedBox(height: 12),
          if (selected?.type == 'bool')
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text('Enabled'),
              subtitle: Text(
                selected?.sensitive == true
                    ? 'Administrator authorization is required.'
                    : 'Wallpaper HTTP opt-in affects wallpaper fetches only.',
              ),
              value: _valueController.text.toLowerCase() == 'true',
              onChanged: _busy || !_selectedCanEdit
                  ? null
                  : (value) => setState(
                      () => _valueController.text = value.toString(),
                    ),
            )
          else
            TextField(
              controller: _valueController,
              enabled: _selectedCanEdit && selected?.type != 'secret',
              autocorrect: false,
              enableSuggestions: false,
              decoration: InputDecoration(
                labelText: selected?.type == 'secret'
                    ? 'Private value'
                    : 'Value',
                helperText: selected?.type == 'secret'
                    ? 'The device requests this through a private prompt.'
                    : selected?.sensitive == true
                    ? 'Administrator authorization is required.'
                    : null,
                errorText: _fieldErrors[_selectedKey],
              ),
            ),
          if (_fieldErrors.isNotEmpty)
            ..._fieldErrors.entries.map(
              (entry) => ListTile(
                contentPadding: EdgeInsets.zero,
                leading: const Icon(Icons.error_outline, color: Colors.redAccent),
                title: Text(entry.key),
                subtitle: Text(entry.value),
              ),
            ),
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            title: const Text('Persist changes'),
            subtitle: const Text(
              'Selected set/reset changes are session-only when off.',
            ),
            value: _persist,
            onChanged: _busy ? null : (value) => setState(() => _persist = value),
          ),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              OutlinedButton(
                onPressed: _busy ? null : _refresh,
                child: const Text('config list'),
              ),
              OutlinedButton(
                onPressed: _busy || selected == null
                    ? null
                    : () => _result(() => widget.actions.get(selected.key)),
                child: const Text('config get'),
              ),
              FilledButton(
                onPressed: _busy || !_selectedCanEdit ? null : _setSelected,
                child: const Text('config set'),
              ),
              OutlinedButton(
                onPressed: _busy || !_selectedCanEdit
                    ? null
                    : () => _result(
                        () => widget.actions.reset(
                          selected!.key,
                          persist: _persist,
                        ),
                      ),
                child: const Text('config reset'),
              ),
              OutlinedButton(
                onPressed: _busy
                    ? null
                    : () => _result(
                        () => widget.actions.resetAll(persist: _persist),
                      ),
                child: const Text('reset all'),
              ),
              OutlinedButton(
                onPressed: _busy ? null : () => _result(widget.actions.diff),
                child: const Text('config diff'),
              ),
              OutlinedButton(
                onPressed: _busy ? null : () => _result(widget.actions.save),
                child: const Text('config save'),
              ),
            ],
          ),
          const Divider(height: 32),
          TextField(
            controller: _terminalController,
            autocorrect: false,
            enableSuggestions: false,
            decoration: InputDecoration(
              labelText: 'Remote terminal',
              helperText:
                  'Secret prompts are answered privately, never inline or in history.',
              suffixIcon: IconButton(
                tooltip: 'Run command',
                onPressed: _busy ? null : _runTerminal,
                icon: const Icon(Icons.play_arrow),
              ),
            ),
            onSubmitted: _busy ? null : (_) => _runTerminal(),
          ),
          if (_busy) ...[
            const SizedBox(height: 12),
            const LinearProgressIndicator(),
          ],
          if (_output.isNotEmpty) ...[
            const SizedBox(height: 12),
            SelectableText(_output),
          ],
        ],
      ),
    );
  }
}

class _SecretPromptDialog extends StatefulWidget {
  const _SecretPromptDialog({required this.prompt});

  final RuntimeSecretPrompt prompt;

  @override
  State<_SecretPromptDialog> createState() => _SecretPromptDialogState();
}

class _SecretPromptDialogState extends State<_SecretPromptDialog> {
  final _secret = TextEditingController();
  Timer? _timeout;

  @override
  void initState() {
    super.initState();
    _timeout = Timer(const Duration(seconds: 30), () {
      if (mounted) Navigator.of(context).pop();
    });
  }

  @override
  void dispose() {
    _timeout?.cancel();
    _secret.clear();
    _secret.dispose();
    super.dispose();
  }

  void _submit() => Navigator.of(context).pop(_secret.text);

  String get _label {
    final name = switch (widget.prompt.field) {
      'admin.password' => 'administrator password',
      'wifi.password' => 'Wi-Fi password',
      _ => 'secret value',
    };
    if (widget.prompt.isConfirmation) return 'Confirm $name';
    if (widget.prompt.confirm) return 'New $name';
    return name[0].toUpperCase() + name.substring(1);
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: const Text('Private device input'),
    content: Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text('Requested by ${widget.prompt.field}'),
        const SizedBox(height: 8),
        TextField(
          controller: _secret,
          autofocus: true,
          obscureText: true,
          autocorrect: false,
          enableSuggestions: false,
          decoration: InputDecoration(
            labelText: _label,
            helperText: 'Device limit: ${widget.prompt.maxBytes} bytes',
          ),
          onSubmitted: (_) => _submit(),
        ),
      ],
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.of(context).pop(),
        child: const Text('Cancel'),
      ),
      FilledButton(
        onPressed: _submit,
        child: const Text('Send privately'),
      ),
    ],
  );
}
