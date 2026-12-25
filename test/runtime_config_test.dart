import 'dart:async';
import 'dart:convert';

// ignore: deprecated_member_use
import 'package:flutter/material.dart'
    show MaterialApp, DropdownButtonFormField, FilledButton, TextField;
import 'package:flutter_test/flutter_test.dart';
import 'package:espos_tether/src/runtime_config_actions.dart';
import 'package:espos_tether/src/runtime_config_codec.dart';
import 'package:espos_tether/src/runtime_config_console.dart';
import 'package:espos_tether/src/serial_protocol.dart';

void main() {
  group('runtime config output codec', () {
    test('parses the specified sorted registry metadata rows', () {
      final fields = RuntimeConfigCodec.parseList(
        'OK\tlist\n'
        'security.edit_password_required\tbool\treadonly\n'
        'wifi.password\tsecret\twritable,sensitive\n'
        'wallpaper.url\turl\tunsupported,sensitive\n'
        'wifi.ssid\tstring\twritable',
      );
      expect(fields.map((field) => field.key), [
        'security.edit_password_required',
        'wifi.password',
        'wallpaper.url',
        'wifi.ssid',
      ]);
      expect(fields[0].readOnly, isTrue);
      expect(fields[1].sensitive, isTrue);
      expect(fields[1].type, 'secret');
      expect(fields[2].unsupported, isTrue);
    });

    test('decodes all documented output escapes and UTF-8', () {
      expect(
        RuntimeConfigCodec.decodeEscaped(r'Cafe \tnaïve\\path\n\x01'),
        'Cafe \tnaïve\\path\n\u0001',
      );
    });

    test('maps stable per-field error line to a field error', () {
      final result = RuntimeConfigCodec.parseResult(
        'ERROR\tINVALID_VALUE\twifi.ssid\tSSID\\ttoo long',
      );
      expect(result.fieldErrors, {'wifi.ssid': 'SSID\ttoo long'});
      expect(result.output, startsWith('ERROR\tINVALID_VALUE'));
    });

    test('parses get values without adding a second validator', () {
      final result = RuntimeConfigCodec.parseResult(
        'OK\tget\twifi.ssid\tCafe\\tNorth',
      );
      expect(result.key, 'wifi.ssid');
      expect(result.value, 'Cafe\tNorth');
    });

    test('rejects malformed metadata and invalid escapes', () {
      expect(
        () => RuntimeConfigCodec.parseList('OK\tlist\nwifi.ssid\tstring'),
        throwsFormatException,
      );
      expect(() => RuntimeConfigCodec.decodeEscaped(r'\q'), throwsFormatException);
    });
  });

  group('secret prompt framing', () {
    test('answers the same pending command using a dedicated secret frame', () async {
      final sent = <String>[];
      final protocol = SerialProtocol(sent.add);
      final pending = protocol.command(
        'config set wifi.password --persist',
        onPrompt: (prompt) async {
          expect(prompt.id, 1);
          expect(prompt.field, 'wifi.password');
          expect(prompt.maxBytes, 64);
          return 'private-value';
        },
      );
      final command = jsonDecode(sent.single) as Map<String, dynamic>;
      expect(command['line'], 'config set wifi.password --persist');
      expect(command['line'], isNot(contains('private-value')));
      protocol.addData(
        '{"v":1,"type":"prompt","id":1,"kind":"secret",'
        '"key":"wifi.password","max_bytes":64,"confirm":false}\n',
      );
      await Future<void>.delayed(Duration.zero);
      final secret = jsonDecode(sent.last) as Map<String, dynamic>;
      expect(secret, {
        'v': 1,
        'type': 'secret',
        'id': 1,
        'value': 'private-value',
      });
      protocol.addData(
        '{"v":1,"type":"output","id":1,"data":"OK\\tset\\twifi.password"}\n',
      );
      expect(await pending, 'OK\tset\twifi.password');
    });

    test('cancel and timeout use a dedicated cancel frame', () async {
      final sent = <String>[];
      final never = Completer<String?>();
      final protocol = SerialProtocol(
        sent.add,
        secretPromptTimeout: const Duration(milliseconds: 15),
        onPrompt: (_) => never.future,
      );
      final pending = protocol.command('auth');
      protocol.addData(
        '{"v":1,"type":"prompt","id":1,"kind":"secret",'
        '"key":"admin.password","max_bytes":127,"confirm":false}\n',
      );
      await Future<void>.delayed(const Duration(milliseconds: 30));
      expect(jsonDecode(sent.last), {'v': 1, 'type': 'cancel', 'id': 1});
      protocol.addData(
        '{"v":1,"type":"output","id":1,"data":"ERROR\\tSECRET_REQUIRED\\t-\\tcancelled"}\n',
      );
      expect(await pending, startsWith('ERROR\tSECRET_REQUIRED'));
    });

    test('confirmed admin setup accepts two prompts on the same command ID', () async {
      final sent = <String>[];
      var promptCount = 0;
      final protocol = SerialProtocol(
        sent.add,
        onPrompt: (prompt) async {
          expect(prompt.id, 1);
          promptCount++;
          if (promptCount == 1) {
            expect(prompt.confirm, isTrue);
            expect(prompt.isConfirmation, isFalse);
          } else {
            expect(prompt.confirm, isFalse);
            expect(prompt.isConfirmation, isTrue);
          }
          return 'admin-secret';
        },
      );
      final pending = protocol.command('set-edit-password --prompt');
      protocol.addData(
        '{"v":1,"type":"prompt","id":1,"kind":"secret",'
        '"key":"admin.password","max_bytes":127,"confirm":true}\n',
      );
      await Future<void>.delayed(Duration.zero);
      expect((jsonDecode(sent.last) as Map)['type'], 'secret');
      protocol.addData(
        '{"v":1,"type":"prompt","id":1,"kind":"secret",'
        '"key":"admin.password","max_bytes":127,"confirm":false}\n',
      );
      await Future<void>.delayed(Duration.zero);
      expect(promptCount, 2);
      expect(
        (jsonDecode(sent.last) as Map)['type'],
        'secret',
      );
      expect((jsonDecode(sent.last) as Map)['type'], 'secret');
      protocol.addData(
        '{"v":1,"type":"output","id":1,"data":"OK\\tadmin-password-set"}\n',
      );
      expect(await pending, 'OK\tadmin-password-set');
    });

    test('user cancellation sends cancel without exposing secret in a command', () async {
      final sent = <String>[];
      final protocol = SerialProtocol(sent.add, onPrompt: (_) async => null);
      final pending = protocol.command('auth');
      protocol.addData(
        '{"v":1,"type":"prompt","id":1,"kind":"secret",'
        '"key":"admin.password","max_bytes":127,"confirm":false}\n',
      );
      await Future<void>.delayed(Duration.zero);
      expect(jsonDecode(sent.last), {'v': 1, 'type': 'cancel', 'id': 1});
      protocol.addData(
        '{"v":1,"type":"output","id":1,"data":"ERROR\\tSECRET_REQUIRED\\t-\\tcancelled"}\n',
      );
      await pending;
    });
  });

  test('command adapter uses exact config syntax and keeps values in frames', () async {
    final commands = <String>[];
    final frameValues = <String>[];
    final actions = TetherRuntimeConfigActions((line, {onPrompt}) async {
      commands.add(line);
      if (line == 'config list') {
        return 'OK\tlist\n'
            'wifi.password\tsecret\twritable,sensitive\n'
            'wifi.ssid\tstring\twritable,sensitive';
      }
      if (line.startsWith('config set wifi.password')) {
        final value = await onPrompt!(
          const SerialSecretPrompt(
            id: 11,
            field: 'wifi.password',
            maxBytes: 64,
          ),
        );
        if (value != null) frameValues.add(value);
      }
      return 'OK\tset';
    });
    await actions.list();
    await actions.set('wifi.ssid', 'Cafe North', persist: true);
    await actions.setSecret(
      'wifi.password',
      persist: true,
      requestSecret: (_) async => 'not-in-command',
    );
    expect(commands, [
      'config list',
      'config set wifi.ssid "Cafe North" --persist',
      'config set wifi.password --persist',
    ]);
    expect(frameValues, ['not-in-command']);
    expect(commands.join('\n'), isNot(contains('not-in-command')));
  });

  test('terminal blocks inline password forms and rewrites safe auth', () async {
    final commands = <String>[];
    final actions = TetherRuntimeConfigActions((line, {onPrompt}) async {
      commands.add(line);
      return 'OK\tauthorized';
    });
    final blocked = await actions.terminal(
      'config set wifi.password obvious-secret',
      requestSecret: (_) async => null,
    );
    expect(blocked.output, startsWith('ERROR\tSECRET_REQUIRED'));
    expect(commands, isEmpty);
    await actions.terminal('auth', requestSecret: (_) async => null);
    expect(commands, ['auth --prompt']);
  });

  testWidgets('runtime UI keeps secret response out of command text', (
    tester,
  ) async {
    final actions = _FakeRuntimeConfigActions();
    await tester.pumpWidget(
      MaterialApp(home: RuntimeConfigConsole(actions: actions)),
    );
    await tester.pumpAndSettle();
    expect(find.text('wifi.ssid · string'), findsOneWidget);

    await tester.tap(find.byType(DropdownButtonFormField<String>));
    await tester.pumpAndSettle();
    await tester.tap(find.text('wifi.password · secret · sensitive').last);
    await tester.pumpAndSettle();
    await tester.tap(find.text('config set'));
    await tester.pump();
    expect(actions.secretSetCalls, 1);
    await tester.pump(const Duration(milliseconds: 250));
    expect(find.text('Private device input'), findsOneWidget);
    final privateField = tester.widget<TextField>(find.byType(TextField).last);
    expect(privateField.obscureText, isTrue);
    await tester.enterText(find.byType(TextField).last, 'wifi secret not inline');
    await tester.tap(find.text('Send privately'));
    await tester.pumpAndSettle();

    expect(actions.privateValues, ['wifi secret not inline']);
    expect(actions.terminalCommands, isEmpty);
    expect(find.textContaining('wifi secret not inline'), findsNothing);
  });

  testWidgets('unsupported registry rows are visible and disabled', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(home: RuntimeConfigConsole(actions: _FakeRuntimeConfigActions())),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byType(DropdownButtonFormField<String>));
    await tester.pumpAndSettle();
    await tester.tap(find.text('wallpaper.url · url · unsupported').last);
    await tester.pumpAndSettle();
    expect(find.text('Unsupported by this firmware'), findsOneWidget);
    expect(
      tester.widget<FilledButton>(
        find.widgetWithText(FilledButton, 'config set'),
      ).onPressed,
      isNull,
    );
  });

  testWidgets('field errors are shown from firmware without client validation', (
    tester,
  ) async {
    final actions = _FakeRuntimeConfigActions()..rejectNextSet = true;
    await tester.pumpWidget(
      MaterialApp(home: RuntimeConfigConsole(actions: actions)),
    );
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField).first, 'raw candidate value');
    await tester.tap(find.text('config set'));
    await tester.pumpAndSettle();
    expect(actions.lastSetValue, 'raw candidate value');
    expect(find.text('SSID rejected by firmware'), findsNWidgets(2));
  });

  testWidgets('confirmed admin setup uses a second private prompt', (
    tester,
  ) async {
    final actions = _FakeRuntimeConfigActions();
    await tester.pumpWidget(
      MaterialApp(home: RuntimeConfigConsole(actions: actions)),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Authorize'));
    await tester.pump(const Duration(milliseconds: 250));
    expect(find.text('New administrator password'), findsOneWidget);
    await tester.enterText(find.byType(TextField).last, 'new-admin-password');
    await tester.tap(find.text('Send privately'));
    await tester.pump(const Duration(milliseconds: 250));
    expect(find.text('Confirm administrator password'), findsOneWidget);
    await tester.enterText(find.byType(TextField).last, 'new-admin-password');
    await tester.tap(find.text('Send privately'));
    await tester.pumpAndSettle();
    expect(actions.privateValues, ['new-admin-password']);
  });
}

class _FakeRuntimeConfigActions implements RuntimeConfigActions {
  final privateValues = <String>[];
  final terminalCommands = <String>[];
  int secretSetCalls = 0;
  bool rejectNextSet = false;
  String? lastSetValue;

  @override
  Future<List<RuntimeConfigField>> list() async => const [
    RuntimeConfigField(key: 'wifi.ssid', type: 'string', readOnly: false),
    RuntimeConfigField(
      key: 'wifi.password',
      type: 'secret',
      readOnly: false,
      sensitive: true,
    ),
    RuntimeConfigField(
      key: 'wallpaper.url',
      type: 'url',
      readOnly: false,
      unsupported: true,
    ),
  ];

  @override
  Future<RuntimeConfigResult> get(String key) async =>
      RuntimeConfigResult(output: 'OK\tget\t$key\t<redacted>');

  @override
  Future<RuntimeConfigResult> set(
    String key,
    String value, {
    required bool persist,
  }) async {
    lastSetValue = value;
    if (rejectNextSet) {
      rejectNextSet = false;
      return RuntimeConfigResult(
        output: 'ERROR\tINVALID_VALUE\t$key\tSSID rejected by firmware',
        fieldErrors: {key: 'SSID rejected by firmware'},
      );
    }
    return RuntimeConfigResult(output: 'OK\tset\t$key');
  }

  @override
  Future<RuntimeConfigResult> setSecret(
    String key, {
    required bool persist,
    required RuntimeSecretInput requestSecret,
  }) async {
    secretSetCalls++;
    final value = await requestSecret(
      RuntimeSecretPrompt(id: 1, field: key, maxBytes: 64),
    );
    if (value != null) privateValues.add(value);
    return RuntimeConfigResult(output: 'OK\tset\t$key');
  }

  @override
  Future<RuntimeConfigResult> reset(
    String key, {
    required bool persist,
  }) async => RuntimeConfigResult(output: 'OK\treset\t$key');

  @override
  Future<RuntimeConfigResult> resetAll({required bool persist}) async =>
      const RuntimeConfigResult(output: 'OK\treset\tall');

  @override
  Future<RuntimeConfigResult> diff() async =>
      const RuntimeConfigResult(output: 'OK\tdiff');

  @override
  Future<RuntimeConfigResult> save() async =>
      const RuntimeConfigResult(output: 'OK\tsave\tno_changes');

  @override
  Future<RuntimeConfigResult> terminal(
    String command, {
    required RuntimeSecretInput requestSecret,
  }) async {
    terminalCommands.add(command);
    return RuntimeConfigResult(output: 'OK\tterminal');
  }

  @override
  Future<RuntimeConfigResult> authorize(RuntimeSecretInput requestSecret) async {
    final first = await requestSecret(
      const RuntimeSecretPrompt(
        id: 2,
        field: 'admin.password',
        maxBytes: 127,
        confirm: true,
      ),
    );
    final second = await requestSecret(
      const RuntimeSecretPrompt(
        id: 2,
        field: 'admin.password',
        maxBytes: 127,
        isConfirmation: true,
      ),
    );
    if (first != null && first == second) privateValues.add(first);
    return const RuntimeConfigResult(output: 'OK\tauthorized');
  }
}
