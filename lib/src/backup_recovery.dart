import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:file_selector/file_selector.dart';
// ignore: deprecated_member_use
import 'package:flutter/material.dart';

import 'runtime_config_console.dart';

/// Settings-only backup using the authenticated firmware registry. Secrets are
/// excluded; this is not a raw flash/NVS backup.
abstract interface class BackupRecoveryTransport {
  bool get available;
  String get unavailableReason;
  Future<String> exportBackup();
  Future<String> restoreBackup();
}

class RegistryBackupRecoveryTransport implements BackupRecoveryTransport {
  const RegistryBackupRecoveryTransport({
    required this.actions,
    required this.deviceId,
    required this.requestSecret,
  });

  final RuntimeConfigActions actions;
  final String deviceId;
  final RuntimeSecretInput requestSecret;

  String _digest(Map<String, dynamic> settings) {
    final sorted = Map.fromEntries(
      settings.entries.toList()..sort((a, b) => a.key.compareTo(b.key)),
    );
    final canonical = jsonEncode({
      'format': 'espos-settings-backup',
      'version': 1,
      'device_id': deviceId,
      'settings': sorted,
    });
    return sha256.convert(utf8.encode(canonical)).toString();
  }

  @override
  bool get available => deviceId.isNotEmpty;

  @override
  String get unavailableReason =>
      'Connect to a paired device to export or restore non-secret settings.';

  @override
  Future<String> exportBackup() async {
    final fields = await actions.list();
    final values = <String, String>{};
    for (final field in fields) {
      if (field.unsupported || field.readOnly || field.sensitive) continue;
      final result = await actions.get(field.key);
      if (result.fieldErrors.isNotEmpty || result.key != field.key) {
        throw StateError('Could not read setting ${field.key}');
      }
      values[field.key] = result.value ?? '';
    }
    final location = await getSaveLocation(
      suggestedName: 'espos-settings-$deviceId.json',
      acceptedTypeGroups: const [
        XTypeGroup(label: 'EspOS settings backup', extensions: ['json']),
      ],
    );
    if (location == null) return 'Backup cancelled; no file was written.';
    final checksum = _digest(values);
    final file = XFile.fromData(
      utf8.encode(
        const JsonEncoder.withIndent('  ').convert({
          'format': 'espos-settings-backup',
          'version': 1,
          'device_id': deviceId,
          'created_utc': DateTime.now().toUtc().toIso8601String(),
          'settings': values,
          'sha256': checksum,
        }),
      ),
      name: location.path.split(RegExp(r'[/\\]')).last,
      mimeType: 'application/json',
    );
    await file.saveTo(location.path);
    return 'Exported ${values.length} non-secret settings to ${location.path}. '
        'Wi-Fi/admin credentials and raw flash contents are not included.';
  }

  @override
  Future<String> restoreBackup() async {
    final file = await openFile(
      acceptedTypeGroups: const [
        XTypeGroup(label: 'EspOS settings backup', extensions: ['json']),
      ],
    );
    if (file == null) return 'Restore cancelled; the device was not changed.';
    final decoded = jsonDecode(await file.readAsString());
    if (decoded is! Map<String, dynamic> ||
        decoded['format'] != 'espos-settings-backup' ||
        decoded['version'] != 1 ||
        decoded['device_id'] != deviceId ||
        decoded['settings'] is! Map<String, dynamic>) {
      throw const FormatException(
        'Backup format or device ID is invalid; no settings were changed.',
      );
    }
    final settings = decoded['settings'] as Map<String, dynamic>;
    if (decoded['sha256'] is! String ||
        decoded['sha256'] != _digest(settings) ||
        settings.values.any((value) => value is! String)) {
      throw const FormatException(
        'Backup checksum or setting values are invalid; no settings were changed.',
      );
    }
    final fields = await actions.list();
    final byKey = {for (final field in fields) field.key: field};
    final applied = <String>[];
    final authorization = await actions.authorize(requestSecret);
    if (authorization.output.startsWith('ERROR\t')) {
      throw StateError(
        'Admin authorization was not granted; no settings changed.',
      );
    }
    for (final entry in settings.entries) {
      final field = byKey[entry.key];
      if (entry.value is! String ||
          field == null ||
          field.unsupported ||
          field.readOnly ||
          field.sensitive) {
        throw FormatException(
          'Backup contains an unsupported or sensitive setting: ${entry.key}',
        );
      }
      final result = await actions.set(
        entry.key,
        entry.value as String,
        persist: true,
      );
      if (result.fieldErrors.isNotEmpty ||
          result.output.startsWith('ERROR\t')) {
        throw StateError(
          'Restore stopped at ${entry.key}; previously applied settings: '
          '${applied.join(', ')}',
        );
      }
      applied.add(entry.key);
    }
    return 'Restored ${applied.length} non-secret settings. '
        'Restore is sequential; check device settings if interrupted.';
  }
}

/// Safe fallback when no paired device connection exists.
class UnavailableBackupRecoveryTransport implements BackupRecoveryTransport {
  const UnavailableBackupRecoveryTransport();

  @override
  bool get available => false;

  @override
  String get unavailableReason =>
      'No paired device connection is available. Full-flash backup/restore is not supported.';

  @override
  Future<String> exportBackup() => Future.error(
    StateError('Device backup is unavailable; no backup data was created.'),
  );

  @override
  Future<String> restoreBackup() => Future.error(
    StateError('Device restore is unavailable; no device data was changed.'),
  );
}

class BackupRecoveryPage extends StatefulWidget {
  const BackupRecoveryPage({super.key, required this.transport});

  final BackupRecoveryTransport transport;

  @override
  State<BackupRecoveryPage> createState() => _BackupRecoveryPageState();
}

class _BackupRecoveryPageState extends State<BackupRecoveryPage> {
  bool _busy = false;
  String _status = '';

  Future<void> _run(Future<String> Function() operation) async {
    if (_busy || !widget.transport.available) return;
    setState(() {
      _busy = true;
      _status = '';
    });
    try {
      _status = await operation();
    } catch (error) {
      _status = 'Operation failed safely: $error';
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('Backup & recovery')),
    body: ListView(
      padding: const EdgeInsets.all(20),
      children: [
        const Icon(Icons.shield_outlined, size: 44),
        const SizedBox(height: 12),
        Text(
          widget.transport.available
              ? 'Authenticated device backup and restore'
              : 'Backup and restore unavailable',
          style: Theme.of(context).textTheme.titleLarge,
        ),
        const SizedBox(height: 8),
        Text(
          widget.transport.available
              ? 'Settings are read through the paired authenticated device connection.'
              : widget.transport.unavailableReason,
        ),
        const SizedBox(height: 16),
        const Text(
          'This exports settings through the paired authenticated connection. '
          'Wi-Fi/admin credentials and raw flash contents are excluded. Restore '
          'checks the format and device ID, then applies settings sequentially.',
        ),
        const SizedBox(height: 20),
        FilledButton.icon(
          onPressed: _busy || !widget.transport.available
              ? null
              : () => _run(widget.transport.exportBackup),
          icon: const Icon(Icons.download_outlined),
          label: const Text('Export device backup'),
        ),
        OutlinedButton.icon(
          onPressed: _busy || !widget.transport.available
              ? null
              : _confirmRestore,
          icon: const Icon(Icons.restore),
          label: const Text('Restore device backup'),
        ),
        if (_busy) ...[
          const SizedBox(height: 12),
          const LinearProgressIndicator(),
        ],
        if (_status.isNotEmpty) ...[
          const SizedBox(height: 12),
          SelectableText(_status),
        ],
      ],
    ),
  );

  Future<void> _confirmRestore() async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Restore settings?'),
        content: const Text(
          'Settings will be applied one at a time to this device. '
          'A failure may leave a partial restore. Secrets and raw flash data '
          'are not restored.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Restore settings'),
          ),
        ],
      ),
    );
    if (confirmed == true && mounted) {
      await _run(widget.transport.restoreBackup);
    }
  }
}
