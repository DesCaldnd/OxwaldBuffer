import 'package:buffer_app/ecosystem/buffer_account.dart';
import 'package:buffer_app/ecosystem/native_pass_login.dart';
import 'package:buffer_app/ecosystem/push_registration.dart';
import 'package:buffer_app/ui/app_router.dart';
import 'package:buffer_app/ui/buffer_app.dart';
import 'package:buffer_app/ui/routes.dart';
import 'package:buffer_app/ui/screens/account/account_screen.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:oxwald_auth/oxwald_auth.dart';
import 'package:oxwald_proto/oxwald_proto.dart' as proto;

import '../support/fakes.dart';
import '../support/golden.dart';

void main() {
  const personalKey =
      '589442533a1c1041a02bd2a65f3dd0c999f2632e177f7e233c44258cbd147350';

  test('a personal push selects Personal while Family is active', () async {
    final client = FakeBufferClient(Samples.text());
    expect(client.state.active?.id, nsFamily.id);

    expect(await openPushSpace(client, personalKey, () => true), isTrue);
    expect(client.state.active?.id, nsPersonal.id);
    expect(await openPushSpace(client, personalKey, () => true), isTrue);
    expect(client.calls, ['switchTo:${nsPersonal.id}']);
  });

  test('an unknown space or a changed account leaves Family active', () async {
    final client = FakeBufferClient(Samples.text());

    expect(await openPushSpace(client, 'unknown', () => true), isFalse);
    expect(await openPushSpace(client, personalKey, () => false), isFalse);
    expect(client.state.active?.id, nsFamily.id);
    expect(client.calls, isEmpty);
  });

  testWidgets('Account is part of Settings and Add opens account spaces', (
    tester,
  ) async {
    setViewSize(tester, const Size(390, 844));
    final client = FakeBufferClient(Samples.text());
    final account =
        BufferAccount(
            client: client,
            platform: NativePassLogin(),
            storage: InMemorySecureStorage(),
            deviceName: 'Test device',
            devicePlatform: proto.DevicePlatform.DEVICE_PLATFORM_ANDROID,
          )
          ..principal = const AuthPrincipal(
            userId: 'user',
            deviceId: 'device',
            appId: 'oxwald.buffer',
            appTier: proto.AppTier.APP_TIER_ECOSYSTEM,
            email: 'buffer@example.test',
            scopes: {'groups:write'},
          );

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          ...fakeOverrides(client: client),
          bufferAccountProvider.overrideWith((_) => account),
          initialLocationProvider.overrideWithValue(Routes.account),
        ],
        child: const BufferApp(),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('buffer@example.test'), findsOneWidget);
    expect(find.byType(AccountSettingsSection), findsOneWidget);

    await tester.tap(find.text('Добавить неймспейс'));
    await tester.pumpAndSettle();
    expect(find.byType(AddAccountSpaceScreen), findsOneWidget);
    expect(find.byType(AccountSpaces), findsOneWidget);
  });
}
