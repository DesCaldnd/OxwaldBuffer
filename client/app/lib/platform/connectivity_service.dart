import 'package:connectivity_plus/connectivity_plus.dart';

import 'platform_interfaces.dart';

/// [ConnectivityService] backed by connectivity_plus.
class PlusConnectivity implements ConnectivityService {
  PlusConnectivity([Connectivity? connectivity])
      : _c = connectivity ?? Connectivity();

  final Connectivity _c;

  @override
  Stream<bool> get changes => _c.onConnectivityChanged
      .map((r) => r.any((x) => x != ConnectivityResult.none))
      .distinct();
}
