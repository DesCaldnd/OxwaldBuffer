import 'dart:async';

import 'package:buffer_app/platform/platform_services.dart';
import 'package:buffer_app/state/connection_lifecycle.dart';
import 'package:buffer_app/state/providers.dart';
import 'package:buffer_app/ui/app_router.dart';
import 'package:buffer_app/ui/buffer_app.dart';
import 'package:buffer_app/ui/routes.dart';
import 'package:buffer_core/buffer_core.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/fakes.dart';

class FakeConnectivity implements ConnectivityService {
  final ctl = StreamController<bool>.broadcast();
  @override
  Stream<bool> get changes => ctl.stream;
}

void main() {
  late FakeBufferClient client;
  late FakeConnectivity net;

  setUp(() {
    client = FakeBufferClient();
    net = FakeConnectivity();
  });

  Future<void> pump(WidgetTester t, {required bool desktop}) async {
    final platform = PlatformServices.noop(desktop: desktop, mac: desktop)
        .copyWith(connectivity: net);
    await t.pumpWidget(ProviderScope(
      overrides: [
        ...fakeOverrides(client: client),
        platformServicesProvider.overrideWithValue(platform),
      ],
      child: const ConnectionLifecycle(child: SizedBox()),
    ));
  }

  Future<void> background(WidgetTester t) async {
    for (final s in [
      AppLifecycleState.inactive,
      AppLifecycleState.hidden,
      AppLifecycleState.paused,
    ]) {
      t.binding.handleAppLifecycleStateChanged(s);
    }
    await t.pump();
  }

  Future<void> foreground(WidgetTester t) async {
    for (final s in [
      AppLifecycleState.hidden,
      AppLifecycleState.inactive,
      AppLifecycleState.resumed,
    ]) {
      t.binding.handleAppLifecycleStateChanged(s);
    }
    await t.pump();
  }

  List<String> lifecycleCalls() =>
      client.calls.where((c) => c.startsWith('onApp') || c.startsWith('onNet')).toList();

  testWidgets('mobile: background suspends, foreground resumes', (t) async {
    await pump(t, desktop: false);
    await background(t);
    expect(lifecycleCalls(), ['onAppPaused']);
    await foreground(t);
    expect(lifecycleCalls(), ['onAppPaused', 'onAppResumed']);
  });

  testWidgets('desktop keeps syncing in background; resume still verifies',
      (t) async {
    await pump(t, desktop: true);
    await background(t);
    expect(lifecycleCalls(), isEmpty);
    await foreground(t);
    expect(lifecycleCalls(), ['onAppResumed']);
  });

  testWidgets('hiding the app flushes the offline cache (all platforms)',
      (t) async {
    for (final desktop in [false, true]) {
      client.calls.clear();
      await pump(t, desktop: desktop);
      await background(t);
      expect(client.calls.where((c) => c == 'flushCache'), hasLength(1),
          reason: desktop ? 'desktop' : 'mobile');
      await foreground(t);
      await t.pumpWidget(const SizedBox());
    }
  });

  testWidgets('connectivity changes are forwarded', (t) async {
    await pump(t, desktop: false);
    net.ctl.add(false);
    await t.pump();
    net.ctl.add(true);
    await t.pump();
    expect(lifecycleCalls(), ['onNetworkChanged:false', 'onNetworkChanged:true']);
    await t.pumpWidget(const SizedBox());
    net.ctl.add(false);
    await t.pump();
    expect(lifecycleCalls(), hasLength(2), reason: 'unsubscribed on dispose');
  });

  testWidgets('BufferApp installs the lifecycle wiring', (t) async {
    await t.pumpWidget(ProviderScope(
      overrides: [
        ...fakeOverrides(client: client),
        platformServicesProvider.overrideWithValue(
            PlatformServices.noop(desktop: false).copyWith(connectivity: net)),
      ],
      child: const BufferApp(),
    ));
    await t.pump();
    expect(find.byType(ConnectionLifecycle), findsOneWidget);
    await background(t);
    await foreground(t);
    expect(lifecycleCalls(), ['onAppPaused', 'onAppResumed']);
  });

  testWidgets('reconnect shows «Переподключение…», not the offline banner',
      (t) async {
    client = FakeBufferClient(
        Samples.home(connection: ConnectionStatus.reconnecting));
    await t.pumpWidget(ProviderScope(
      overrides: [
        ...fakeOverrides(client: client),
        initialLocationProvider.overrideWithValue(Routes.home),
      ],
      child: const BufferApp(),
    ));
    await t.pump();
    expect(find.text('Переподключение…'), findsWidgets);
    expect(find.textContaining('Нет соединения.', findRichText: true),
        findsNothing);
    client.emit(Samples.offline());
    await t.pump();
    await t.pump();
    expect(find.textContaining('Нет соединения.', findRichText: true),
        findsOneWidget);
  });
}
