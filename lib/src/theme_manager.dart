// ignore: deprecated_member_use
import 'package:flutter/material.dart';

import 'runtime_config_console.dart';

class ThemeManagerPage extends StatefulWidget {
  const ThemeManagerPage({
    super.key,
    required this.actions,
    required this.requestSecret,
  });

  final RuntimeConfigActions actions;
  final RuntimeSecretInput requestSecret;

  @override
  State<ThemeManagerPage> createState() => _ThemeManagerPageState();
}

class _ThemeManagerPageState extends State<ThemeManagerPage> {
  static const _sourceKeys = <String, String>{
    'theme.manifest_url': 'Theme manifest URL',
    'theme.repository': 'Theme repository',
    'theme.branch': 'Theme branch',
  };

  final Map<String, TextEditingController> _controllers = {};
  final Map<String, RuntimeConfigField> _fields = {};
  final Map<String, String> _errors = {};
  String _status = '';
  bool _persist = false;
  bool _busy = false;

  List<RuntimeConfigField> get _managedFields => _fields.values
      .where((field) => _sourceKeys.containsKey(field.key) ||
          field.key.startsWith('appearance.'))
      .toList();

  TextEditingController _controller(String key) =>
      _controllers.putIfAbsent(key, TextEditingController.new);

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    for (final controller in _controllers.values) {
      controller.dispose();
    }
    super.dispose();
  }

  Future<void> _load() async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _errors.clear();
    });
    try {
      final fields = await widget.actions.list();
      _fields
        ..clear()
        ..addEntries(fields
            .where((field) =>
                _sourceKeys.containsKey(field.key) ||
                field.key.startsWith('appearance.'))
            .map((field) => MapEntry(field.key, field)));
      for (final field in _managedFields) {
        final result = await widget.actions.get(field.key);
        if (result.value != null) _controller(field.key).text = result.value!;
        _errors.addAll(result.fieldErrors);
      }
      _status = _managedFields.isEmpty
          ? 'This firmware exposes no theme or appearance registry fields.'
          : 'Theme and appearance values loaded from the firmware registry.';
    } catch (error) {
      _status = 'Could not load theme settings: $error';
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _apply(RuntimeConfigField field) async {
    if (_busy || field.readOnly || field.unsupported) return;
    setState(() {
      _busy = true;
      _errors.remove(field.key);
    });
    try {
      // Sensitive registry entries require a private admin challenge first.
      if (field.sensitive) {
        final authorization = await widget.actions.authorize(widget.requestSecret);
        if (authorization.output.startsWith('ERROR')) {
          _status = authorization.output;
          _errors.addAll(authorization.fieldErrors);
          return;
        }
      }
      final result = await widget.actions.set(
        field.key,
        _controller(field.key).text,
        persist: _persist,
      );
      _errors.addAll(result.fieldErrors);
      _status = result.output;
      if (result.fieldErrors.isEmpty && result.output.startsWith('OK')) {
        _status = 'Applied ${field.key}.\n${result.output}';
      }
    } catch (error) {
      _status = 'Update failed: $error';
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  String _label(RuntimeConfigField field) =>
      _sourceKeys[field.key] ?? field.key.substring('appearance.'.length);

  Widget _fieldEditor(RuntimeConfigField field) {
    final name = _label(field);
    final unsupported = field.unsupported;
    final readOnly = field.readOnly && !unsupported;
    final canEdit = !unsupported && !field.readOnly;
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (field.type == 'bool')
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: Text(name),
              subtitle: Text(unsupported
                  ? 'Unsupported by this firmware'
                  : readOnly
                      ? 'Read-only on this firmware'
                      : field.sensitive
                          ? 'Administrator authorization is required.'
                          : field.key),
              value: _controller(field.key).text.toLowerCase() == 'true',
              onChanged: _busy || !canEdit
                  ? null
                  : (value) => setState(
                      () => _controller(field.key).text = value.toString()),
            )
          else
            TextField(
              controller: _controller(field.key),
              enabled: !_busy && canEdit,
              autocorrect: false,
              enableSuggestions: false,
              decoration: InputDecoration(
                labelText: name,
                helperText: unsupported
                    ? 'Unsupported by this firmware'
                    : readOnly
                        ? 'Read-only on this firmware'
                        : field.sensitive
                            ? 'Administrator authorization is requested privately before applying.'
                            : '${field.key} · ${field.type}',
                errorText: _errors[field.key],
                suffixIcon: canEdit
                    ? IconButton(
                        tooltip: 'Apply ${field.key}',
                        onPressed: _busy ? null : () => _apply(field),
                        icon: const Icon(Icons.check),
                      )
                    : null,
              ),
            ),
          if (field.type == 'bool' && canEdit)
            Align(
              alignment: Alignment.centerRight,
              child: TextButton.icon(
                onPressed: _busy ? null : () => _apply(field),
                icon: const Icon(Icons.check),
                label: Text('Apply ${field.key}'),
              ),
            ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(
      title: const Text('Theme & appearance'),
      actions: [
        IconButton(
          tooltip: 'Reload from device',
          onPressed: _busy ? null : _load,
          icon: const Icon(Icons.refresh),
        ),
        TextButton.icon(
          onPressed: _busy
              ? null
              : () async {
                  setState(() => _busy = true);
                  try {
                    final result = await widget.actions.authorize(widget.requestSecret);
                    _status = result.output;
                  } catch (error) {
                    _status = 'Authorization failed: $error';
                  } finally {
                    if (mounted) setState(() => _busy = false);
                  }
                },
          icon: const Icon(Icons.lock_open),
          label: const Text('Authorize'),
        ),
      ],
    ),
    body: ListView(
      padding: const EdgeInsets.all(20),
      children: [
        const Text(
          'Values come from the device registry. Firmware validates changes; this screen does not fetch or publish themes.',
        ),
        const SizedBox(height: 16),
        if (_managedFields.any((field) => _sourceKeys.containsKey(field.key))) ...[
          Text('Theme source', style: Theme.of(context).textTheme.titleMedium),
          const SizedBox(height: 8),
          for (final key in _sourceKeys.keys)
            if (_fields[key] case final field?) _fieldEditor(field)
            else ListTile(
              contentPadding: EdgeInsets.zero,
              title: Text(_sourceKeys[key]!),
              subtitle: const Text('Not reported by this firmware'),
              leading: const Icon(Icons.help_outline),
            ),
        ],
        if (_managedFields.any((field) => field.key.startsWith('appearance.'))) ...[
          const SizedBox(height: 8),
          Text('Appearance', style: Theme.of(context).textTheme.titleMedium),
          const SizedBox(height: 8),
          for (final field in _managedFields
              .where((field) => field.key.startsWith('appearance.')))
            _fieldEditor(field),
        ] else
          const ListTile(
            contentPadding: EdgeInsets.zero,
            title: Text('Appearance settings'),
            subtitle: Text('No appearance.* fields are reported by this firmware.'),
          ),
        SwitchListTile(
          contentPadding: EdgeInsets.zero,
          title: const Text('Persist changes'),
          subtitle: const Text('Ask firmware to persist each applied value.'),
          value: _persist,
          onChanged: _busy ? null : (value) => setState(() => _persist = value),
        ),
        OutlinedButton.icon(
          onPressed: _busy
              ? null
              : () async {
                  setState(() => _busy = true);
                  try {
                    final result = await widget.actions.save();
                    _status = result.output;
                  } catch (error) {
                    _status = 'Save failed: $error';
                  } finally {
                    if (mounted) setState(() => _busy = false);
                  }
                },
          icon: const Icon(Icons.save_outlined),
          label: const Text('config save'),
        ),
        if (_busy) const LinearProgressIndicator(),
        if (_status.isNotEmpty) ...[
          const SizedBox(height: 12),
          SelectableText(_status),
        ],
      ],
    ),
  );
}
