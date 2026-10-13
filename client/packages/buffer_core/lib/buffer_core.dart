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
export 'src/client/session_cache.dart';
export 'src/files/buffer_files.dart';
export 'src/files/download_journal.dart';
export 'src/files/fake_files.dart';
export 'src/files/file_io.dart';
export 'src/files/files_engine.dart';
export 'src/files/models.dart';
export 'src/keys/key_manager.dart';
export 'src/lan/lan_discovery.dart'
    show LanDiscovery, LanEndpoint, LanSighting, UdpLanDiscovery;
export 'src/bt/ble_radio.dart';
export 'src/bt/bt_crypto.dart'
    show
        btServiceUuid,
        btRxCharacteristicUuid,
        btTxCharacteristicUuid,
        btTagPrefix,
        isBtTag,
        uuidBytes,
        uuidString;
export 'src/bt/bt_transport.dart' show BtOptions, BtTransport;
export 'src/lan/lan_address_book.dart';
export 'src/lan/lan_peers.dart';
export 'src/lan/lan_transport.dart' show LanOptions, LanTransport;
export 'src/lan/peer_transport.dart';
export 'src/namespaces/namespace_config.dart';
export 'src/namespaces/namespace_repository.dart';
export 'src/storage/local_cache.dart';
export 'src/storage/namespace_cache.dart';
export 'src/storage/namespace_secrets.dart';
export 'src/storage/sqlite_local_cache.dart';
export 'src/storage/stores.dart';
export 'src/sync/backoff.dart';
export 'src/sync/sync_engine.dart';
export 'src/telemetry/instrumentation.dart';
export 'src/telemetry/reasons.dart';
export 'src/telemetry/redaction.dart'
    show
        errorFingerprint,
        errorTypeName,
        messageDroppedTypes,
        redactMessage,
        redactNativeTrace,
        redactStackTrace,
        scrubMessage;
export 'src/telemetry/telemetry.dart';
