import 'dart:async';

import 'package:buffer_app/l10n/gen/app_localizations.dart';
import 'package:buffer_app/platform/launch_intents.dart';
import 'package:buffer_app/platform/platform_services.dart';
import 'package:buffer_app/state/providers.dart';
import 'package:buffer_app/ui/app_router.dart';
import 'package:buffer_app/ui/buffer_app.dart';
import 'package:buffer_app/ui/launch_intent_listener.dart';
import 'package:buffer_app/ui/routes.dart';
import 'package:buffer_app/ui/screens/add_namespace/add_namespace_screen.dart';
import 'package:buffer_app/ui/screens/home/home_screen.dart';
import 'package:buffer_app/ui/screens/welcome/welcome_screen.dart';
import 'package:buffer_core/buffer_core.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../support/fakes.dart';
import '../../support/golden.dart';

typedef Finished = ({String message, bool ok, bool background});

/// Launch intents driven by the test (like the platform channel: buffered
/// until the app listens).
class FakeLaunchIntents implements LaunchIntentService {
  final ctl = StreamController<LaunchIntent>();
  final finished = <Finished>[];

  void send(LaunchIntent i) => ctl.add(i);

  @override
  Stream<LaunchIntent> get intents => ctl.stream;

  @override
  Future<void> finishQuickAction(
      {required String message,
      required bool ok,
      required bool background}) async {
    finished.add((message: message, ok: ok, background: background));
  }

  /// What the platform reports as a pending / running quick action.
  bool busy = false;

  @override
  Future<bool> quickActionBusy() async => busy;
}

const _timeout = Duration(seconds: 5);
final _pinned =
    'buffer://clip.home.lan:7443/other#fp=${sampleCertHex.toUpperCase()}';

Widget _app(FakeLaunchIntents launch,
        {FakeBufferClient? client,
        String location = Routes.home,
        FakeDeviceAuth? auth,
        List<bool>? secure}) =>
    ProviderScope(
      overrides: [
        ...fakeOverrides(
            client: client,
            desktop: false,
            deviceAuth: auth,
            settings: AppSettings(biometricLock: auth != null)),
        if (secure != null)
          secureWindowProvider.overrideWithValue((on) async => secure.add(on)),
        initialLocationProvider.overrideWithValue(location),
        launchIntentsProvider.overrideWithValue(launch),
        quickActionConnectTimeoutProvider.overrideWithValue(_timeout),
      ],
      child: const BufferApp(),
    );

Future<void> _pump(WidgetTester t, Widget app, {bool settle = true}) async {
  setViewSize(t, GoldenSize.compact.size);
  await t.pumpWidget(app);
  // The connecting indicator animates forever.
  settle ? await t.pumpAndSettle() : await t.pump(const Duration(seconds: 1));
}

/// Lets toasts / success flashes of the actions expire.
Future<void> _drain(WidgetTester t) async {
  await t.pumpAndSettle();
  await t.pump(const Duration(seconds: 5));
  await t.pumpAndSettle();
}

String _text(WidgetTester t, String key) => t
    .widget<TextField>(find.descendant(
        of: find.byKey(ValueKey(key)), matching: find.byType(TextField)))
    .controller!
    .text;

AppLocalizations _l(WidgetTester t) =>
    AppLocalizations.of(
        t.element(find.byType(LaunchIntentListener, skipOffstage: false)));

String _back(WidgetTester t) => MaterialLocalizations.of(
        t.element(find.byType(AddNamespaceScreen)))
    .backButtonTooltip;

String _location(WidgetTester t) {
  final c = ProviderScope.containerOf(t.element(find.byType(BufferApp)));
  return c.read(routerProvider).state.matchedLocation;
}

void main() {
  group('connect links', () {
    testWidgets('cold start: unknown namespace opens the add flow prefilled',
        (t) async {
      final launch = FakeLaunchIntents()..send(LinkLaunch(_pinned));
      final client = FakeBufferClient();
      await _pump(t, _app(launch, client: client));

      expect(find.byType(AddNamespaceScreen), findsOneWidget);
      expect(_text(t, 'add-server'), _pinned);
      expect(_text(t, 'add-namespace'), 'other');
      expect(find.text(_l(t).linkPinned), findsOneWidget);
      expect(client.calls.where((c) => c.startsWith('switchTo')), isEmpty);

      // «Далее» uses the pinned link (no TOFU): straight to the password.
      await t.tap(find.byKey(const ValueKey('add-submit')));
      await t.pumpAndSettle();
      expect(client.calls, contains('checkLink:other'));
    });

    testWidgets('first launch (no namespaces): link opens the add flow',
        (t) async {
      final launch = FakeLaunchIntents();
      await _pump(t, _app(launch, client: FakeBufferClient(Samples.welcome)));
      expect(find.byType(WelcomeScreen), findsOneWidget);

      launch.send(LinkLaunch(_pinned));
      await t.pumpAndSettle();
      expect(find.byType(AddNamespaceScreen), findsOneWidget);
      expect(_text(t, 'add-server'), _pinned);

      // Back returns to the welcome screen.
      await t.tap(find.byTooltip(_back(t)));
      await t.pumpAndSettle();
      expect(find.byType(WelcomeScreen), findsOneWidget);
    });

    testWidgets('namespace already added: switches to it', (t) async {
      final launch = FakeLaunchIntents();
      final client = FakeBufferClient();
      await _pump(t, _app(launch, client: client, location: Routes.devices));

      launch.send(const LinkLaunch('buffer://buffer.acme.io:7443/team-dev'));
      await t.pumpAndSettle();
      expect(client.calls, contains('switchTo:ns-work'));
      expect(client.state.active?.id, 'ns-work');
      expect(_location(t), Routes.home);
      expect(find.byType(HomeScreen), findsOneWidget);
      expect(find.byType(AddNamespaceScreen), findsNothing);
    });

    testWidgets('link to the active namespace does not switch again',
        (t) async {
      final launch = FakeLaunchIntents();
      final client = FakeBufferClient();
      await _pump(t, _app(launch, client: client, location: Routes.history));

      launch.send(LinkLaunch(
          'buffer://clip.home.lan:7443/family#fp=${sampleCertHex.toUpperCase()}'));
      await t.pumpAndSettle();
      expect(client.calls.where((c) => c.startsWith('switchTo')), isEmpty);
      expect(_location(t), Routes.home);
    });

    testWidgets('add screen already open: the form is replaced, label kept',
        (t) async {
      final launch = FakeLaunchIntents();
      await _pump(t, _app(launch));
      launch.send(const LinkLaunch('buffer://typo.example:1/first'));
      await t.pumpAndSettle();
      expect(_text(t, 'add-namespace'), 'first');
      await t.enterText(
          find.descendant(
              of: find.byKey(const ValueKey('add-label')),
              matching: find.byType(TextField)),
          'Дом');
      await t.pump();

      launch.send(LinkLaunch(_pinned));
      await t.pumpAndSettle();
      expect(find.byType(AddNamespaceScreen), findsOneWidget);
      expect(_text(t, 'add-server'), _pinned);
      expect(_text(t, 'add-namespace'), 'other');
      expect(_text(t, 'add-label'), 'Дом');
      // Pushed once: one back returns home.
      await t.tap(find.byTooltip(_back(t)));
      await t.pumpAndSettle();
      expect(find.byType(AddNamespaceScreen), findsNothing);
      expect(find.byType(HomeScreen), findsOneWidget);
    });

    testWidgets('invalid link: add flow shows it and refuses it', (t) async {
      final launch = FakeLaunchIntents()
        ..send(const LinkLaunch('buffer://clip.home.lan:7443/family#fp=zz'));
      await _pump(t, _app(launch));
      expect(find.byType(AddNamespaceScreen), findsOneWidget);
      expect(_text(t, 'add-server'), 'buffer://clip.home.lan:7443/family#fp=zz');

      await t.tap(find.byKey(const ValueKey('add-submit')));
      await t.pumpAndSettle();
      expect(find.text(_l(t).errorInvalidAddress), findsOneWidget);
    });
  });

  group('quick actions', () {
    testWidgets('send clipboard pushes and goes back to the background',
        (t) async {
      final launch = FakeLaunchIntents();
      final client = FakeBufferClient();
      await _pump(t, _app(launch, client: client));

      launch.send(const QuickActionLaunch(QuickAction.sendClipboard));
      await _drain(t);
      expect(client.calls, contains('push'));
      expect(launch.finished,
          [(message: _l(t).toastPushed('Семья'), ok: true, background: true)]);
    });

    testWidgets('copy latest pulls into the clipboard', (t) async {
      final launch = FakeLaunchIntents()
        ..send(const QuickActionLaunch(QuickAction.copyLatest));
      final client = FakeBufferClient();
      await _pump(t, _app(launch, client: client));
      await _drain(t);
      expect(client.calls, contains('pull'));
      expect(launch.finished,
          [(message: _l(t).toastPulled, ok: true, background: true)]);
    });

    testWidgets('actions run one at a time, in order', (t) async {
      final launch = FakeLaunchIntents();
      final client = FakeBufferClient()..delay = const Duration(seconds: 1);
      await _pump(t, _app(launch, client: client));

      launch
        ..send(const QuickActionLaunch(QuickAction.sendClipboard))
        ..send(const QuickActionLaunch(QuickAction.copyLatest));
      await t.pump();
      await t.pump();
      expect(client.calls.where((c) => c == 'push' || c == 'pull'), ['push']);
      await _drain(t);
      expect(client.calls.where((c) => c == 'push' || c == 'pull'),
          ['push', 'pull']);
      expect(launch.finished.map((f) => f.message),
          [_l(t).toastPushed('Семья'), _l(t).toastPulled]);
    });

    testWidgets('no namespace: explains and stays open', (t) async {
      final launch = FakeLaunchIntents()
        ..send(const QuickActionLaunch(QuickAction.sendClipboard));
      final client = FakeBufferClient(Samples.welcome);
      await _pump(t, _app(launch, client: client));
      await _drain(t);
      expect(client.calls, isNot(contains('push')));
      expect(launch.finished, [
        (message: _l(t).quickActionNoNamespace, ok: false, background: false)
      ]);
      expect(find.byType(WelcomeScreen), findsOneWidget);
    });

    testWidgets('session ended: stays open for the relogin', (t) async {
      final launch = FakeLaunchIntents();
      final client = FakeBufferClient()
        ..failures['pull'] = StateError('no active namespace');
      await _pump(t, _app(launch, client: client));

      launch.send(const QuickActionLaunch(QuickAction.copyLatest));
      await _drain(t);
      expect(launch.finished,
          [(message: _l(t).sessionTitle, ok: false, background: false)]);
    });

    testWidgets('other failures report and go back', (t) async {
      final launch = FakeLaunchIntents();
      final client = FakeBufferClient()
        ..failures['push'] = ServerUnavailableException('refused');
      await _pump(t, _app(launch, client: client));

      launch.send(const QuickActionLaunch(QuickAction.sendClipboard));
      await _drain(t);
      expect(launch.finished, [
        (message: _l(t).errorServerUnavailable, ok: false, background: true)
      ]);
    });

    testWidgets('empty clipboard is reported', (t) async {
      final launch = FakeLaunchIntents();
      final client = FakeBufferClient();
      final platform = PlatformServices.noop(desktop: false);
      await _pump(
          t,
          ProviderScope(
            overrides: [
              ...fakeOverrides(client: client, platform: platform),
              launchIntentsProvider.overrideWithValue(launch),
            ],
            child: const BufferApp(),
          ));

      launch.send(const QuickActionLaunch(QuickAction.sendClipboard));
      await _drain(t);
      expect(client.calls, isNot(contains('push')));
      expect(launch.finished,
          [(message: _l(t).toastLocalEmpty, ok: false, background: true)]);
    });

    testWidgets('waits for the connection attempt before sending', (t) async {
      final launch = FakeLaunchIntents();
      final client = FakeBufferClient(
          Samples.home(connection: ConnectionStatus.connecting));
      await _pump(t, _app(launch, client: client), settle: false);

      launch.send(const QuickActionLaunch(QuickAction.sendClipboard));
      await t.pump();
      await t.pump(const Duration(seconds: 1));
      expect(client.calls, isNot(contains('push')));
      expect(launch.finished, isEmpty);

      client.update((s) => s.copyWith(connection: ConnectionStatus.online));
      await _drain(t);
      expect(client.calls, contains('push'));
      expect(launch.finished.single.ok, isTrue);
    });

    testWidgets('connection attempt timing out still runs the action',
        (t) async {
      final launch = FakeLaunchIntents();
      final client = FakeBufferClient(
          Samples.home(connection: ConnectionStatus.reconnecting))
        ..pushResult = PushResult.queued;
      await _pump(t, _app(launch, client: client), settle: false);

      launch.send(const QuickActionLaunch(QuickAction.sendClipboard));
      await t.pump();
      await t.pump(_timeout - const Duration(milliseconds: 100));
      expect(client.calls, isNot(contains('push')));
      await t.pump(const Duration(milliseconds: 200));
      await t.pump(const Duration(seconds: 5));
      expect(client.calls, contains('push'));
      expect(launch.finished,
          [(message: _l(t).toastQueued, ok: true, background: true)]);
    });
  });

  group('app lock (S12)', () {
    AppLockState lock(WidgetTester t) =>
        ProviderScope.containerOf(t.element(find.byType(BufferApp)))
            .read(appLockProvider);

    testWidgets('copy latest asks for the unlock before copying', (t) async {
      final auth = FakeDeviceAuth()..hold = true;
      final launch = FakeLaunchIntents()
        ..busy = true
        ..send(const QuickActionLaunch(QuickAction.copyLatest));
      final client = FakeBufferClient();
      await _pump(t, _app(launch, client: client, auth: auth), settle: false);
      // One prompt: the action's own (the gate does not prompt as well).
      expect(auth.calls, 1);
      expect(client.calls, isNot(contains('pull')));
      launch.busy = false;
      auth.release(true);
      await _drain(t);
      expect(auth.calls, 1);
      expect(client.calls, contains('pull'));
      expect(launch.finished,
          [(message: _l(t).toastPulled, ok: true, background: true)]);
    });

    testWidgets('copy latest refused when the unlock fails; stays open',
        (t) async {
      final auth = FakeDeviceAuth()..results.add(false);
      final launch = FakeLaunchIntents()
        ..busy = true
        ..send(const QuickActionLaunch(QuickAction.copyLatest));
      final client = FakeBufferClient();
      await _pump(t, _app(launch, client: client, auth: auth));
      await _drain(t);
      expect(client.calls, isNot(contains('pull')));
      expect(launch.finished, [
        (message: _l(t).quickActionLocked, ok: false, background: false)
      ]);
      // The cancelled prompt is not shown again by itself.
      expect(auth.calls, 1);
      expect(lock(t).locked, isTrue);
    });

    testWidgets('send clipboard runs without a prompt racing it', (t) async {
      final auth = FakeDeviceAuth()..hold = true;
      final launch = FakeLaunchIntents()..busy = true;
      final client = FakeBufferClient()..delay = const Duration(seconds: 1);
      await _pump(t, _app(launch, client: client, auth: auth), settle: false);
      expect(auth.calls, 0, reason: 'platform reports a pending action');
      launch.send(const QuickActionLaunch(QuickAction.sendClipboard));
      await t.pump();
      await t.pump();
      expect(client.calls, contains('push'));
      expect(auth.calls, 0);
      launch.busy = false;
      await t.pump(const Duration(seconds: 2));
      await t.pump();
      expect(launch.finished.single.ok, isTrue);
      // Prompted once the action is done.
      expect(auth.calls, 1);
      auth.release(true);
      await _drain(t);
    });

    testWidgets('a link switches the namespace only after the unlock',
        (t) async {
      final auth = FakeDeviceAuth()..hold = true;
      final launch = FakeLaunchIntents();
      final client = FakeBufferClient();
      await _pump(t, _app(launch, client: client, auth: auth), settle: false);
      launch.send(const LinkLaunch('buffer://buffer.acme.io:7443/team-dev'));
      await t.pump();
      await t.pump();
      expect(client.calls, isNot(contains('switchTo:ns-work')));
      auth.release(true);
      await t.pumpAndSettle();
      expect(client.calls, contains('switchTo:ns-work'));
    });

    testWidgets('the window is secure while the lock is enabled', (t) async {
      final secure = <bool>[];
      await _pump(t,
          _app(FakeLaunchIntents(), auth: FakeDeviceAuth(), secure: secure));
      expect(secure, [true]);
    });
  });
}
