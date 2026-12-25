// ignore: deprecated_member_use
import 'package:flutter/material.dart';

class SetupCredentials {
  const SetupCredentials({required this.ssid});

  final String ssid;
}

class SetupWizard extends StatefulWidget {
  const SetupWizard({
    super.key,
    required this.ports,
    required this.selectedPort,
    required this.onPortChanged,
    required this.onRefreshPorts,
    required this.onSubmit,
  });

  final List<String> ports;
  final String? selectedPort;
  final ValueChanged<String?> onPortChanged;
  final Future<void> Function() onRefreshPorts;
  final Future<void> Function(SetupCredentials credentials) onSubmit;

  @override
  State<SetupWizard> createState() => _SetupWizardState();
}

class _SetupWizardState extends State<SetupWizard> {
  final _formKey = GlobalKey<FormState>();
  final _ssid = TextEditingController();
  bool _busy = false;
  String? _error;
  String? _success;

  @override
  void dispose() {
    _ssid.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    if (_busy || !_formKey.currentState!.validate()) return;
    if (widget.selectedPort == null) {
      setState(() => _error = 'Connect the device by USB and refresh ports.');
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
      _success = null;
    });
    try {
      await widget.onSubmit(
        SetupCredentials(
          ssid: _ssid.text,
        ),
      );
      if (mounted) {
        setState(() => _success =
            'Setup sent over USB. The device is connecting to your network.');
      }
    } catch (error) {
      if (mounted) setState(() => _error = 'Setup failed: $error');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: const Text('Set up your EspOS device'),
    content: SizedBox(
      width: 480,
      child: SingleChildScrollView(
        child: Form(
          key: _formKey,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              const Text(
                'First install uses the authenticated USB cable only. '
                'Tether never sends setup credentials through the recovery Wi-Fi network. '
                'The device will request passwords in private, non-echo prompts.',
              ),
              const SizedBox(height: 16),
              DropdownButtonFormField<String>(
                initialValue: widget.selectedPort,
                decoration: const InputDecoration(labelText: 'USB device'),
                items: widget.ports
                    .map((port) => DropdownMenuItem(value: port, child: Text(port)))
                    .toList(),
                onChanged: _busy ? null : widget.onPortChanged,
                validator: (value) =>
                    value == null ? 'Connect the device by USB' : null,
              ),
              Align(
                alignment: Alignment.centerLeft,
                child: TextButton.icon(
                  onPressed: _busy ? null : widget.onRefreshPorts,
                  icon: const Icon(Icons.refresh),
                  label: const Text('Refresh USB devices'),
                ),
              ),
              TextFormField(
                controller: _ssid,
                autocorrect: false,
                enableSuggestions: false,
                decoration: const InputDecoration(
                  labelText: 'Wi-Fi network name (SSID)',
                  helperText: 'Spaces and Unicode are supported.',
                ),
              ),
              if (_busy) ...[
                const SizedBox(height: 16),
                const LinearProgressIndicator(),
                const SizedBox(height: 8),
                const Text('Pairing and configuring over USB…'),
              ],
              if (_error != null) ...[
                const SizedBox(height: 12),
                Text(_error!, style: TextStyle(color: Theme.of(context).colorScheme.error)),
              ],
              if (_success != null) ...[
                const SizedBox(height: 12),
                Text(_success!, style: TextStyle(color: Theme.of(context).colorScheme.primary)),
              ],
            ],
          ),
        ),
      ),
    ),
    actions: [
      TextButton(
        onPressed: _busy ? null : () => Navigator.of(context).pop(),
        child: const Text('Close'),
      ),
      FilledButton.icon(
        onPressed: _busy ? null : _submit,
        icon: const Icon(Icons.usb),
        label: const Text('Set up over USB'),
      ),
    ],
  );
}
