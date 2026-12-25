// ignore: deprecated_member_use
import 'package:flutter/material.dart'
    show MaterialApp, TextField, OutlinedButton, FilledButton;
import 'package:flutter_test/flutter_test.dart';
import 'package:espos_tether/src/backup_recovery.dart';
import 'package:espos_tether/src/runtime_config_console.dart';
import 'package:espos_tether/src/theme_manager.dart';

void main() {
  testWidgets(
    'theme manager edits registry sources and propagates persistence',
    (tester) async {
      final actions = _FakeThemeActions();
      var secretRequests = 0;
      await tester.pumpWidget(
        MaterialApp(
          home: ThemeManagerPage(
            actions: actions,
            requestSecret: (_) async {
              secretRequests++;
              return 'admin-only-test-value';
            },
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('Theme manifest URL'), findsOneWidget);
      expect(find.text('Theme repository'), findsOneWidget);
      expect(find.text('Theme branch'), findsOneWidget);
      expect(find.text('accent_color'), findsOneWidget);

      await tester.enterText(
        find.widgetWithText(TextField, 'Theme manifest URL'),
        'https://themes.example/manifest.json',
      );
      await tester.tap(find.byTooltip('Apply theme.manifest_url'));
      await tester.pumpAndSettle();

      expect(actions.lastSet, (
        'theme.manifest_url',
        'https://themes.example/manifest.json',
        false,
      ));
      expect(actions.calls.take(2), ['authorize', 'set']);
      expect(secretRequests, 1);

      await tester.enterText(
        find.widgetWithText(TextField, 'Theme repository'),
        'owner/assets',
      );
      await tester.tap(find.byTooltip('Apply theme.repository'));
      await tester.pumpAndSettle();
      expect(actions.lastSet, ('theme.repository', 'owner/assets', false));

      await tester.enterText(
        find.widgetWithText(TextField, 'Theme branch'),
        'main',
      );
      await tester.tap(find.byTooltip('Apply theme.branch'));
      await tester.pumpAndSettle();
      expect(actions.lastSet, ('theme.branch', 'main', false));

      await tester.enterText(
        find.widgetWithText(TextField, 'accent_color'),
        '#336699',
      );
      await tester.tap(find.byTooltip('Apply appearance.accent_color'));
      await tester.pumpAndSettle();
      expect(actions.lastSet, ('appearance.accent_color', '#336699', false));
      expect(
        tester
            .widget<TextField>(find.widgetWithText(TextField, 'device_name'))
            .enabled,
        isFalse,
      );
    },
  );

  testWidgets('failed private authorization prevents a sensitive update', (
    tester,
  ) async {
    final actions = _FakeThemeActions()
      ..authorizationOutput =
          'ERROR\tAUTH_FAILED\t-\tadmin authorization failed';
    var secretRequests = 0;
    await tester.pumpWidget(
      MaterialApp(
        home: ThemeManagerPage(
          actions: actions,
          requestSecret: (_) async {
            secretRequests++;
            return 'private-test-input';
          },
        ),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.byTooltip('Apply theme.repository'));
    await tester.pumpAndSettle();

    expect(secretRequests, 1);
    expect(actions.calls, ['authorize']);
    expect(actions.lastSet, isNull);
  });

  testWidgets('backup and restore remain disabled without a paired device', (
    tester,
  ) async {
    const transport = UnavailableBackupRecoveryTransport();
    await tester.pumpWidget(
      const MaterialApp(home: BackupRecoveryPage(transport: transport)),
    );
    expect(find.text('Backup and restore unavailable'), findsOneWidget);
    expect(
      tester
          .widget<FilledButton>(
            find.widgetWithText(FilledButton, 'Export device backup'),
          )
          .onPressed,
      isNull,
    );
    expect(
      tester
          .widget<OutlinedButton>(
            find.widgetWithText(OutlinedButton, 'Restore device backup'),
          )
          .onPressed,
      isNull,
    );
    expect(
      find.textContaining('Full-flash backup/restore is not supported'),
      findsOneWidget,
    );
  });

  testWidgets('paired backup restore requires explicit confirmation', (
    tester,
  ) async {
    final transport = _AvailableBackupTransport();
    await tester.pumpWidget(
      MaterialApp(home: BackupRecoveryPage(transport: transport)),
    );
    expect(
      find.text('Authenticated device backup and restore'),
      findsOneWidget,
    );
    await tester.tap(find.text('Restore device backup'));
    await tester.pumpAndSettle();
    expect(transport.restores, 0);
    await tester.tap(find.text('Restore settings'));
    await tester.pumpAndSettle();
    expect(transport.restores, 1);
    expect(find.textContaining('settings restored'), findsOneWidget);
  });
}

class _AvailableBackupTransport implements BackupRecoveryTransport {
  int restores = 0;

  @override
  bool get available => true;

  @override
  String get unavailableReason => '';

  @override
  Future<String> exportBackup() async => 'settings exported';

  @override
  Future<String> restoreBackup() async {
    restores++;
    return 'settings restored';
  }
}

class _FakeThemeActions implements RuntimeConfigActions {
  (String, String, bool)? lastSet;
  final List<String> calls = [];
  String authorizationOutput = 'OK\tauth';

  @override
  Future<List<RuntimeConfigField>> list() async => const [
    RuntimeConfigField(
      key: 'theme.manifest_url',
      type: 'url',
      readOnly: false,
      sensitive: true,
    ),
    RuntimeConfigField(
      key: 'theme.repository',
      type: 'string',
      readOnly: false,
      sensitive: true,
    ),
    RuntimeConfigField(
      key: 'theme.branch',
      type: 'string',
      readOnly: false,
      sensitive: true,
    ),
    RuntimeConfigField(
      key: 'appearance.accent_color',
      type: 'string',
      readOnly: false,
    ),
    RuntimeConfigField(
      key: 'appearance.device_name',
      type: 'string',
      readOnly: true,
    ),
  ];

  @override
  Future<RuntimeConfigResult> get(String key) async => RuntimeConfigResult(
    key: key,
    value: switch (key) {
      'theme.manifest_url' => 'https://example.invalid/manifest.json',
      'theme.repository' => 'owner/assets',
      'theme.branch' => 'main',
      'appearance.accent_color' => '#ffffff',
      'appearance.device_name' => 'EspOS',
      _ => '',
    },
    output: 'OK\tget\t$key\tvalue',
  );

  @override
  Future<RuntimeConfigResult> set(
    String key,
    String value, {
    required bool persist,
  }) async {
    calls.add('set');
    lastSet = (key, value, persist);
    if (value.startsWith('http://')) {
      return RuntimeConfigResult(
        output: 'ERROR\tINVALID_VALUE\t$key\tHTTPS required',
        fieldErrors: {key: 'HTTPS required'},
      );
    }
    return RuntimeConfigResult(output: 'OK\tset\t$key');
  }

  @override
  Future<RuntimeConfigResult> setSecret(
    String key, {
    required bool persist,
    required RuntimeSecretInput requestSecret,
  }) async => const RuntimeConfigResult(output: 'OK\tset\t<redacted>');

  @override
  Future<RuntimeConfigResult> reset(
    String key, {
    required bool persist,
  }) async => RuntimeConfigResult(output: 'OK\treset\t$key');

  @override
  Future<RuntimeConfigResult> resetAll({required bool persist}) async =>
      const RuntimeConfigResult(output: 'OK\treset');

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
  }) async => const RuntimeConfigResult(output: 'OK');

  @override
  Future<RuntimeConfigResult> authorize(
    RuntimeSecretInput requestSecret,
  ) async {
    calls.add('authorize');
    final secret = await requestSecret(
      const RuntimeSecretPrompt(id: 1, field: 'admin', maxBytes: 127),
    );
    if (secret == null) {
      return const RuntimeConfigResult(
        output: 'ERROR\tCANCELLED\t-\tauthorization cancelled',
      );
    }
    return RuntimeConfigResult(output: authorizationOutput);
  }
}
