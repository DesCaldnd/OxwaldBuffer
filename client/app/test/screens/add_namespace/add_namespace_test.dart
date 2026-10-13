import 'package:buffer_app/state/providers.dart';
import 'package:buffer_app/ui/screens/add_namespace/add_namespace_screen.dart';
import 'package:buffer_app/ui/screens/tofu/tofu_dialog.dart';
import 'package:buffer_core/buffer_core.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../support/fakes.dart';
import '../../support/golden.dart';
import 'helpers.dart';

const _compact = Size(390, 844);
const _expanded = Size(1280, 800);

Finder _field(String key) => find.descendant(
    of: find.byKey(ValueKey(key)), matching: find.byType(TextField));

Future<void> _fillServer(WidgetTester t, String server, [String? ns]) async {
  await t.enterText(_field('add-server'), server);
  if (ns != null) await t.enterText(_field('add-namespace'), ns);
  await t.pump();
}

Future<void> _tapSubmit(WidgetTester t) async {
  await t.ensureVisible(find.byKey(const ValueKey('add-submit')));
  await t.tap(find.byKey(const ValueKey('add-submit')));
  await t.pump();
  await t.pump(const Duration(milliseconds: 500));
  await t.pump(const Duration(milliseconds: 500));
}

void main() {
  group('S02 server step', () {
    testWidgets('shows step indicator, fields and «Далее»', (t) async {
      await pumpApp(t, const AddNamespaceScreen(), size: _compact);
      expect(find.text('Новый неймспейс'), findsOneWidget);
      expect(find.text('Сервер'), findsOneWidget);
      expect(find.text('Пароль'), findsOneWidget);
      expect(find.text('Адрес сервера'), findsOneWidget);
      expect(find.text('Имя неймспейса'), findsOneWidget);
      expect(find.text('Цвет'), findsOneWidget);
      expect(find.text('Далее'), findsOneWidget);
    });

    testWidgets('invalid address → field error', (t) async {
      await pumpApp(t, const AddNamespaceScreen(), size: _compact);
      await _fillServer(t, 'not an address', 'family');
      await _tapSubmit(t);
      expect(find.text('Укажите адрес вида host:port'), findsOneWidget);
    });

    testWidgets('invalid namespace → field error', (t) async {
      await pumpApp(t, const AddNamespaceScreen(), size: _compact);
      await _fillServer(t, 'clip.home.lan:7443', 'Bad Name');
      await _tapSubmit(t);
      expect(find.text('Имя: строчные латинские буквы, цифры, . _ -'),
          findsOneWidget);
    });

    testWidgets('connect link fills the name and pins the certificate',
        (t) async {
      final client = FakeBufferClient();
      await pumpApp(t, const AddNamespaceScreen(),
          size: _compact, overrides: fakeOverrides(client: client));
      await _fillServer(t, sampleLink);
      expect(find.text('Отпечаток сертификата из ссылки закреплён'),
          findsOneWidget);
      final ns = t.widget<TextField>(_field('add-namespace'));
      expect(ns.controller!.text, 'family');
      await _tapSubmit(t);
      expect(client.calls, contains('checkLink:family'));
      expect(find.byType(TofuDialog), findsNothing);
      expect(find.text('Пароль неймспейса'), findsOneWidget);
    });

    testWidgets('server unavailable → banner, field detail, «Повторить»',
        (t) async {
      final client = FakeBufferClient()
        ..failures['checkServer'] =
            ServerUnavailableException('connection refused');
      await pumpApp(t, const AddNamespaceScreen(),
          size: _compact, overrides: fakeOverrides(client: client));
      await _fillServer(t, 'clip.home.lan:7443', 'family');
      await _tapSubmit(t);
      expect(find.textContaining('Сервер недоступен.'), findsOneWidget);
      expect(find.textContaining('connection refused'), findsWidgets);
      expect(find.text('Повторить'), findsOneWidget);
    });

    testWidgets('checking state shows «Проверяем сервер…»', (t) async {
      await pumpApp(t, const AddNamespaceScreen(),
          size: _expanded,
          overrides: addOverrides(s02Filled.copyWith(checking: true)));
      expect(find.text('Проверяем сервер…'), findsOneWidget);
      expect(find.text('Отмена'), findsOneWidget);
    });
  });

  group('S03 TOFU', () {
    testWidgets('self-signed → TOFU → trust → password step', (t) async {
      final client = FakeBufferClient();
      await pumpApp(t, const AddNamespaceScreen(),
          size: _compact, overrides: fakeOverrides(client: client));
      await _fillServer(t, 'clip.home.lan:7443', 'family');
      await _tapSubmit(t);
      expect(find.byType(TofuDialog), findsOneWidget);
      expect(find.text('Самоподписанный сертификат'), findsOneWidget);
      expect(find.text('SHA-256'), findsOneWidget);
      await t.tap(find.byKey(const ValueKey('tofu-trust')));
      await t.pump();
      await t.pump(const Duration(milliseconds: 500));
      expect(client.calls, contains('trustServer'));
      expect(find.byType(TofuDialog), findsNothing);
      expect(find.text('Пароль неймспейса'), findsOneWidget);
    });

    testWidgets('CA-valid server → no TOFU dialog, straight to the password',
        (t) async {
      final client = FakeBufferClient()..serverCaValid = true;
      await pumpApp(t, const AddNamespaceScreen(),
          size: _compact, overrides: fakeOverrides(client: client));
      await _fillServer(t, 'clip.example.com:443', 'family');
      await _tapSubmit(t);
      expect(find.byType(TofuDialog), findsNothing);
      expect(client.calls, isNot(contains('trustServer')));
      expect(find.text('Пароль неймспейса'), findsOneWidget);
    });

    testWidgets('cancel → back to the server step', (t) async {
      await pumpApp(t, const AddNamespaceScreen(), size: _expanded);
      await _fillServer(t, 'clip.home.lan:7443', 'family');
      await _tapSubmit(t);
      expect(find.byType(TofuDialog), findsOneWidget);
      await t.tap(find.byKey(const ValueKey('tofu-cancel')));
      await t.pump();
      await t.pump(const Duration(milliseconds: 500));
      expect(find.byType(TofuDialog), findsNothing);
      expect(find.text('Адрес сервера'), findsOneWidget);
    });
  });

  group('S04 password step', () {
    testWidgets('shows summary, note and logs in', (t) async {
      final client = FakeBufferClient();
      await pumpApp(t, const AddNamespaceScreen(),
          size: _compact, overrides: addOverrides(s04State, client: client));
      expect(find.text('family @ clip.home.lan:7443'), findsOneWidget);
      expect(find.text('TLS'), findsOneWidget);
      expect(find.textContaining('Пароль не отправляется на сервер'),
          findsOneWidget);
      await t.enterText(_field('add-password'), 'secret');
      await _tapSubmit(t);
      expect(client.calls, contains('addNamespace:family'));
    });

    testWidgets('empty password → «Введите пароль»', (t) async {
      await pumpApp(t, const AddNamespaceScreen(),
          size: _compact, overrides: addOverrides(s04State));
      await _tapSubmit(t);
      expect(find.text('Введите пароль'), findsOneWidget);
    });

    testWidgets('S04a shows the phase and progress', (t) async {
      await pumpApp(t, const AddNamespaceScreen(),
          size: _expanded,
          overrides: addOverrides(s04State.copyWith(
              loggingIn: true, phase: LoginPhase.derivingKey)));
      expect(find.text('Вычисляем ключ (Argon2id)…'), findsOneWidget);
      expect(find.text('1 / 3'), findsOneWidget);
      expect(find.byType(LinearProgressIndicator), findsOneWidget);
      expect(find.text('Вход…'), findsOneWidget);
    });

    testWidgets('S04b wrong password → field error', (t) async {
      final client = FakeBufferClient()
        ..failures['addNamespace'] = BufferApiException(
            16, ErrorReason.ERROR_REASON_INVALID_CREDENTIALS);
      await pumpApp(t, const AddNamespaceScreen(),
          size: _compact, overrides: addOverrides(s04State, client: client));
      await t.enterText(_field('add-password'), 'wrong');
      await _tapSubmit(t);
      expect(find.text('Неверный пароль или имя неймспейса'), findsOneWidget);
    });

    testWidgets('S04b rate limit counts down and re-enables «Войти»',
        (t) async {
      await pumpApp(t, const AddNamespaceScreen(),
          size: _compact,
          overrides: addOverrides(
              s04State.copyWith(error: AddError.rateLimited, retryAfter: 3)));
      expect(find.text('Войти · 0:03'), findsOneWidget);
      expect(find.textContaining('Повторите через 0:03'), findsOneWidget);
      await t.pump(const Duration(seconds: 1));
      expect(find.text('Войти · 0:02'), findsOneWidget);
      await t.pump(const Duration(seconds: 2));
      expect(find.text('Войти'), findsOneWidget);
    });

    testWidgets('«Назад» returns to the server step (expanded)', (t) async {
      await pumpApp(t, const AddNamespaceScreen(),
          size: _expanded, overrides: addOverrides(s04State));
      await t.tap(find.text('Назад'));
      await t.pump();
      expect(find.text('Адрес сервера'), findsOneWidget);
    });
  });
}
