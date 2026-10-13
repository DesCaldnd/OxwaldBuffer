import 'package:buffer_core/buffer_core.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../platform/platform_services.dart';

/// The single [BufferClient] facade. Overridden in `main.dart` (real client)
/// and in tests (`FakeBufferClient` from test/support/fakes.dart).
final bufferClientProvider = Provider<BufferClient>(
    (ref) => throw UnimplementedError('override bufferClientProvider'));

/// Platform services (clipboard, tray, hotkeys…). Defaults to no-ops.
final platformServicesProvider =
    Provider<PlatformServices>((ref) => PlatformServices.noop());

/// Key-value store for app settings (shared_preferences in the app).
final kvStoreProvider = Provider<KvStore>((ref) => InMemoryKvStore());

/// Clock used for relative times ("2 мин назад"); fixed in goldens.
final clockProvider = Provider<DateTime Function()>((ref) => DateTime.now);

/// Client telemetry (error reports and metrics to the user's own server).
/// Overridden in `main.dart`; null in tests and where not created. Follows
/// the «Отправлять отчёты об ошибках и метрики» setting (ConnectionLifecycle).
final telemetryProvider = Provider<Telemetry?>((ref) => null);
