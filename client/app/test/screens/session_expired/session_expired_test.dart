import 'package:buffer_app/state/providers.dart';
import 'package:buffer_app/ui/screens/session_expired/session_expired_dialog.dart';
import 'package:buffer_core/buffer_core.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../support/fakes.dart';
import '../../support/golden.dart';
import '../add_namespace/helpers.dart';

Widget _host() => const OpenOnStart(open: SessionExpiredDialog.show);

Future<void> _settle(WidgetTester t) async {
  await t.pump();
  await t.pump(const Duration(milliseconds: 500));
}

ClientState _reused() => Samples.home(
    activeId: 'ns-work',
    connection: ConnectionStatus.idle,
    session: const SessionState(
        SessionStatus.needsPassword, SessionEndReason.refreshReused));

Finder get _field => find.descendant(
    of: find.byKey(const ValueKey('relogin-password')),
    matching: find.byType(TextField));

void main() {
  goldenMatrix('s13_session_expired', _host,
      overrides: () => fakeOverrides(state: Samples.sessionExpired()),
      setup: _settle);
  goldenMatrix('s13_session_reused', _host,
      overrides: () => fakeOverrides(state: _reused()), setup: _settle);
  goldenMatrix('s13_session_error', _host,
      overrides: () =>
          reloginOverrides(const LoginFormState(error: LoginError.auth)),
      setup: _settle);
  goldenMatrix('s13_session_busy', _host,
      overrides: () => reloginOverrides(
          const LoginFormState(busy: true, phase: LoginPhase.derivingKey)),
      setup: _settle);
  goldenMatrix('s13_session_rate_limit', _host,
      overrides: () => reloginOverrides(
          const LoginFormState(error: LoginError.rateLimited, retryAfter: 42)),
      setup: _settle);

  testWidgets('expanded: avatar, subtitle, password-changed banner',
      (t) async {
    await pumpApp(t, _host(),
        size: const Size(1280, 800),
        overrides: fakeOverrides(state: Samples.sessionExpired()));
    await _settle(t);
    expect(find.text('Требуется повторный вход'), findsOneWidget);
    expect(find.text('team-dev @ buffer.acme.io'), findsOneWidget);
    expect(find.text('Пароль неймспейса «Работа» был изменён администратором.'),
        findsOneWidget);
    expect(find.text('Новый пароль'), findsOneWidget);
    expect(find.text('Позже'), findsOneWidget);
  });

  testWidgets('compact: reason as text, «Пароль неймспейса»', (t) async {
    await pumpApp(t, _host(), overrides: fakeOverrides(state: _reused()));
    await _settle(t);
    expect(
        find.text('Сессия «Работа» завершена из соображений безопасности: '
            'токен был использован повторно.'),
        findsOneWidget);
    expect(find.text('Пароль неймспейса'), findsOneWidget);
    expect(find.text('team-dev @ buffer.acme.io'), findsNothing);
  });

  testWidgets('«Войти» relogins and closes', (t) async {
    final client = FakeBufferClient(Samples.sessionExpired());
    await pumpApp(t, _host(), overrides: fakeOverrides(client: client));
    await _settle(t);
    await t.enterText(_field, 'new-secret');
    await t.tap(find.byKey(const ValueKey('relogin-submit')));
    await _settle(t);
    expect(client.calls, contains('relogin'));
    expect(find.byType(SessionExpiredDialog), findsNothing);
  });

  testWidgets('empty password does nothing', (t) async {
    final client = FakeBufferClient(Samples.sessionExpired());
    await pumpApp(t, _host(), overrides: fakeOverrides(client: client));
    await _settle(t);
    await t.tap(find.byKey(const ValueKey('relogin-submit')));
    await _settle(t);
    expect(client.calls, isNot(contains('relogin')));
    expect(find.byType(SessionExpiredDialog), findsOneWidget);
  });

  testWidgets('wrong password → «Неверный пароль…»', (t) async {
    final client = FakeBufferClient(Samples.sessionExpired())
      ..failures['relogin'] = BufferApiException(
          16, ErrorReason.ERROR_REASON_INVALID_CREDENTIALS);
    await pumpApp(t, _host(),
        size: const Size(1280, 800), overrides: fakeOverrides(client: client));
    await _settle(t);
    await t.enterText(_field, 'wrong');
    await t.tap(find.byKey(const ValueKey('relogin-submit')));
    await _settle(t);
    expect(find.text('Неверный пароль или имя неймспейса'), findsOneWidget);
    expect(find.byType(SessionExpiredDialog), findsOneWidget);
  });

  group('server password params changed', () {
    const a = Argon2idParams(memoryKib: 65536, iterations: 3, parallelism: 1);
    const b = Argon2idParams(memoryKib: 19456, iterations: 2, parallelism: 1);

    testWidgets('confirm → relogin with acceptParamsChange', (t) async {
      final client = FakeBufferClient(Samples.sessionExpired())
        ..failures['relogin'] = NamespaceParamsChangedException(a, b);
      await pumpApp(t, _host(),
          size: const Size(1280, 800),
          overrides: fakeOverrides(client: client));
      await _settle(t);
      await t.enterText(_field, 'new-secret');
      await t.tap(find.byKey(const ValueKey('relogin-submit')));
      await _settle(t);
      expect(find.text('Параметры пароля изменились'), findsOneWidget);
      expect(client.calls, isNot(contains('relogin:accept')));
      await t.tap(find.text('Продолжить'));
      await _settle(t);
      expect(client.calls, contains('relogin:accept'));
      expect(find.byType(SessionExpiredDialog), findsNothing);
    });

    testWidgets('cancel → no retry, warning shown', (t) async {
      final client = FakeBufferClient(Samples.sessionExpired())
        ..failures['relogin'] = NamespaceParamsChangedException(a, a);
      await pumpApp(t, _host(),
          size: const Size(1280, 800),
          overrides: fakeOverrides(client: client));
      await _settle(t);
      await t.enterText(_field, 'new-secret');
      await t.tap(find.byKey(const ValueKey('relogin-submit')));
      await _settle(t);
      await t.tap(find.text('Отмена'));
      await _settle(t);
      expect(client.calls, isNot(contains('relogin:accept')));
      expect(find.byType(SessionExpiredDialog), findsOneWidget);
      expect(find.text('Параметры пароля изменились'), findsOneWidget);
    });
  });

  testWidgets('weak server params → refusal banner', (t) async {
    final client = FakeBufferClient(Samples.sessionExpired())
      ..failures['relogin'] = WeakParamsException(
          const Argon2idParams(memoryKib: 64, iterations: 1, parallelism: 1),
          Argon2idParams.serverFloor);
    await pumpApp(t, _host(),
        size: const Size(1280, 800), overrides: fakeOverrides(client: client));
    await _settle(t);
    await t.enterText(_field, 'secret');
    await t.tap(find.byKey(const ValueKey('relogin-submit')));
    await _settle(t);
    expect(find.textContaining('Сервер требует небезопасные параметры пароля'),
        findsOneWidget);
    expect(find.textContaining('пароль не использовался'), findsOneWidget);
    expect(find.byType(SessionExpiredDialog), findsOneWidget);
  });

  testWidgets('rate limit disables «Войти» with a countdown', (t) async {
    await pumpApp(t, _host(),
        overrides: reloginOverrides(
            const LoginFormState(error: LoginError.rateLimited, retryAfter: 2)));
    await t.pump();
    expect(find.text('Войти · 0:02'), findsOneWidget);
    await t.pump(const Duration(seconds: 2));
    expect(find.text('Войти'), findsOneWidget);
  });

  testWidgets('«Позже» closes', (t) async {
    await pumpApp(t, _host(),
        overrides: fakeOverrides(state: Samples.sessionExpired()));
    await _settle(t);
    await t.tap(find.byKey(const ValueKey('relogin-later')));
    await _settle(t);
    expect(find.byType(SessionExpiredDialog), findsNothing);
  });
}
