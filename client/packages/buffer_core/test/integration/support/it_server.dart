/// Real buffer-server subprocess for the Dart ⇄ Go interop tests
/// (README §10.3 item 2). Mirrors integration/go/harness_test.go.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:buffer_core/buffer_core.dart' hide Platform;
import 'package:cryptography/dart.dart' show DartSha256;

/// Repository root (this package lives in client/packages/buffer_core).
Directory repoRoot() {
  var d = Directory.current.absolute;
  while (true) {
    if (File('${d.path}/CONTRACT.md').existsSync() &&
        Directory('${d.path}/server').existsSync()) {
      return d;
    }
    final p = d.parent;
    if (p.path == d.path) {
      throw StateError('repository root not found from ${Directory.current}');
    }
    d = p;
  }
}

/// `buffer-server` and the Go `goclient` helper, built once per test file
/// (the Go build cache makes the second build fast). BUFFER_SERVER_BIN /
/// BUFFER_GOCLIENT_BIN may point to prebuilt binaries.
class ItBinaries {
  ItBinaries._(this.server, this.goclient, this._tmp);

  final String server;
  final String goclient;
  final Directory? _tmp;

  static Future<ItBinaries> build() async {
    final env = Platform.environment;
    final tmp = await Directory.systemTemp.createTemp('buffer-it-dart-bin-');
    final exe = Platform.isWindows ? '.exe' : '';
    final root = repoRoot().path;
    Future<String> go(String? prebuilt, String dir, String pkg, String name) async {
      if (prebuilt != null && prebuilt.isNotEmpty) return prebuilt;
      final out = '${tmp.path}/$name$exe';
      final r = await Process.run('go', ['build', '-o', out, pkg],
          workingDirectory: '$root/$dir');
      if (r.exitCode != 0) {
        throw StateError('go build $pkg failed:\n${r.stdout}\n${r.stderr}');
      }
      return out;
    }

    final results = await Future.wait([
      go(env['BUFFER_SERVER_BIN'], 'server', './cmd/buffer-server', 'buffer-server'),
      go(env['BUFFER_GOCLIENT_BIN'], 'integration/go', './cmd/goclient', 'goclient'),
    ]);
    return ItBinaries._(results[0], results[1], tmp);
  }

  Future<void> dispose() async {
    try {
      await _tmp?.delete(recursive: true);
    } on FileSystemException {
      // ignore
    }
  }
}

/// Namespace entry with a plaintext password and cheap Argon2 (fast in
/// pure-Dart Argon2id).
Map<String, Object?> nsPlain(String name, String password) => {
      'name': name,
      'password': password,
      'argon2': {'memory_kib': 64, 'iterations': 1, 'parallelism': 1},
    };

class ItServer {
  ItServer._(this.bin, this.dir, this.port);

  final ItBinaries bin;
  final Directory dir;
  final int port;
  final logs = StringBuffer();
  Process? _proc;
  late String fingerprintHex;

  String get configPath => '${dir.path}/config/config.json';
  String get dataDir => '${dir.path}/data';
  ServerAddress get address => ServerAddress('127.0.0.1', port);

  /// Starts a server with [namespaces]; [extra] is merged into the config
  /// (e.g. `{'tokens': {'access_ttl_minutes': 1}}`).
  static Future<ItServer> start(ItBinaries bin, List<Map<String, Object?>> namespaces,
      {Map<String, Object?> extra = const {}}) async {
    final dir = await Directory.systemTemp.createTemp('buffer-it-dart-');
    final s = ItServer._(bin, dir, await _freePort());
    await Directory('${dir.path}/config').create(recursive: true);
    final cfg = <String, Object?>{
      'listen': '127.0.0.1:${s.port}',
      'public_address': '127.0.0.1:${s.port}',
      'limits': {'login_attempts_per_minute': 1000, 'max_devices_per_namespace': 50},
      'log': {'level': 'debug'},
      'namespaces': namespaces,
      ...extra,
    };
    await File(s.configPath).writeAsString(const JsonEncoder.withIndent('  ').convert(cfg));
    await s._launch();
    return s;
  }

  static Future<int> _freePort() async {
    final s = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
    final p = s.port;
    await s.close();
    return p;
  }

  Future<void> _launch() async {
    final p = _proc = await Process.start(
        bin.server, ['serve', '--config', configPath, '--data-dir', dataDir]);
    p.stdout.transform(utf8.decoder).listen(logs.write);
    p.stderr.transform(utf8.decoder).listen(logs.write);
    var exited = false;
    unawaited(p.exitCode.then((_) => exited = true));
    final deadline = DateTime.now().add(const Duration(seconds: 30));
    while (true) {
      if (exited) throw StateError('buffer-server exited during startup:\n$logs');
      if (DateTime.now().isAfter(deadline)) {
        throw StateError('buffer-server not ready after 30 s:\n$logs');
      }
      if (await _ready()) return;
      await Future<void>.delayed(const Duration(milliseconds: 50));
    }
  }

  Future<bool> _ready() async {
    final cert = File('$dataDir/tls_cert.pem');
    if (!cert.existsSync() || !logs.toString().contains('buffer://')) {
      return false;
    }
    try {
      final sock = await SecureSocket.connect('127.0.0.1', port,
          supportedProtocols: const ['h2'],
          onBadCertificate: (_) => true,
          timeout: const Duration(seconds: 1));
      final der = sock.peerCertificate!.der;
      sock.destroy();
      fingerprintHex = hexEncode(const DartSha256().hashSync(der).bytes);
      return fingerprintHex == pemFingerprint(await cert.readAsString());
    } on Exception {
      return false;
    }
  }

  /// SHA-256 of the first PEM block's DER, lowercase hex.
  static String pemFingerprint(String pem) {
    final b64 = pem
        .split('\n')
        .where((l) => l.isNotEmpty && !l.startsWith('-----'))
        .takeWhile((l) => !l.startsWith('-----'))
        .join();
    return hexEncode(const DartSha256().hashSync(base64.decode(b64)).bytes);
  }

  /// The connect link for [ns] printed in the startup banner.
  String? connectLink(String ns) {
    final re = RegExp(r'buffer://[0-9a-z.:\[\]-]+/' + RegExp.escape(ns) + r'#fp=[0-9A-Fa-f]{64}');
    return re.firstMatch(logs.toString())?.group(0);
  }

  Map<String, Object?> readConfig() =>
      jsonDecode(File(configPath).readAsStringSync()) as Map<String, Object?>;

  /// Rewrites config.json in place (like an operator with an editor).
  Future<void> editConfig(void Function(Map<String, Object?> cfg) edit) async {
    final cfg = readConfig();
    edit(cfg);
    await File(configPath).writeAsString(const JsonEncoder.withIndent('  ').convert(cfg));
  }

  /// Waits until the logs contain [substr] at least [n] times.
  Future<void> waitLog(String substr, {int n = 1, Duration timeout = const Duration(seconds: 15)}) async {
    final deadline = DateTime.now().add(timeout);
    while (substr.allMatches(logs.toString()).length < n) {
      if (DateTime.now().isAfter(deadline)) {
        throw TimeoutException('log line "$substr" x$n not seen');
      }
      await Future<void>.delayed(const Duration(milliseconds: 50));
    }
  }

  Future<void> stop() async {
    final p = _proc;
    if (p != null) {
      p.kill(ProcessSignal.sigterm);
      await p.exitCode.timeout(const Duration(seconds: 15), onTimeout: () {
        p.kill(ProcessSignal.sigkill);
        return -1;
      });
    }
    try {
      await dir.delete(recursive: true);
    } on FileSystemException {
      // ignore
    }
  }
}
