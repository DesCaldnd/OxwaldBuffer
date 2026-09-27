/// Buffer core: pure-Dart client logic (crypto, auth, keys, sync).
///
/// The generated gRPC contract (proto/buffer/v1) is re-exported from
/// `package:buffer_core/api.dart`.
library;

export 'api.dart';
export 'crypto.dart';
export 'src/api/channel_factory.dart';
export 'src/api/errors.dart';
export 'src/auth/auth_manager.dart';
export 'src/client/buffer_client.dart';
export 'src/client/client_state.dart';
export 'src/client/namespace_session.dart';
export 'src/client/server_check.dart';
export 'src/keys/key_manager.dart';
export 'src/namespaces/namespace_config.dart';
export 'src/namespaces/namespace_repository.dart';
export 'src/storage/namespace_secrets.dart';
export 'src/storage/stores.dart';
export 'src/sync/backoff.dart';
export 'src/sync/sync_engine.dart';
