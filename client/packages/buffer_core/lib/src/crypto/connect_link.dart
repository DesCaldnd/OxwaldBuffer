/// Connect link `buffer://<host>:<port>/<ns>#fp=<HEX>` (spec §9).
library;

final namespaceNameRe = RegExp(r'^[a-z0-9][a-z0-9._-]{0,62}$');
final _labelRe = RegExp(r'^[a-z0-9]([a-z0-9-]{0,61}[a-z0-9])?$');
final _portRe = RegExp(r'^[1-9][0-9]{0,4}$');
final _hex64Re = RegExp(r'^[0-9a-fA-F]{64}$');
final _printable = RegExp(r'^[\x21-\x7e]*$');

const defaultPort = 7443;

/// A dialable host and port (host lowercased, IPv6 without brackets).
class ServerAddress {
  const ServerAddress(this.host, this.port);

  final String host;
  final int port;

  bool get isIpv6 => host.contains(':');

  /// `host:port` with IPv6 in brackets.
  @override
  String toString() => isIpv6 ? '[$host]:$port' : '$host:$port';

  @override
  bool operator ==(Object other) =>
      other is ServerAddress && other.host == host && other.port == port;

  @override
  int get hashCode => Object.hash(host, port);

  /// Parses the authority part (spec §9.2 steps 5–6).
  factory ServerAddress.parse(String authority) {
    final a = authority.trim();
    if (a.isEmpty || !_printable.hasMatch(a)) {
      throw FormatException('invalid address', authority);
    }
    String host;
    String? port;
    if (a.startsWith('[')) {
      final end = a.indexOf(']');
      if (end < 0) throw FormatException('unterminated IPv6 literal', a);
      host = _parseIpv6(a.substring(1, end));
      final rest = a.substring(end + 1);
      if (rest.isNotEmpty) {
        if (!rest.startsWith(':')) throw FormatException('junk after IPv6', a);
        port = rest.substring(1);
      }
    } else {
      final i = a.indexOf(':');
      host = (i < 0 ? a : a.substring(0, i)).toLowerCase();
      if (i >= 0) port = a.substring(i + 1);
      if (host.isEmpty || host.length > 253) {
        throw FormatException('invalid host', a);
      }
      for (final label in host.split('.')) {
        if (!_labelRe.hasMatch(label)) throw FormatException('invalid host', a);
      }
    }
    var p = defaultPort;
    if (port != null) {
      if (!_portRe.hasMatch(port)) throw FormatException('invalid port', a);
      p = int.parse(port);
      if (p > 65535) throw FormatException('port out of range', a);
    }
    return ServerAddress(host, p);
  }

  static ServerAddress? tryParse(String s) {
    try {
      return ServerAddress.parse(s);
    } on FormatException {
      return null;
    }
  }

  static String _parseIpv6(String s) {
    if (s.contains('%') || s.contains('.') || s.isEmpty) {
      throw FormatException('invalid IPv6 literal', s);
    }
    try {
      Uri.parseIPv6Address(s);
    } on FormatException {
      throw FormatException('invalid IPv6 literal', s);
    }
    return s.toLowerCase();
  }
}

/// Parsed connect link.
class ConnectLink {
  const ConnectLink({
    required this.address,
    required this.namespace,
    this.certSha256Hex,
  });

  final ServerAddress address;
  final String namespace;

  /// Lowercase hex SHA-256 of the leaf certificate, or null (TOFU).
  final String? certSha256Hex;

  String get host => address.host;
  int get port => address.port;

  static bool looksLikeLink(String s) =>
      s.trim().toLowerCase().startsWith('buffer://');

  factory ConnectLink.parse(String input) {
    final s = input.replaceAll(RegExp(r'^[ \t\r\n]+|[ \t\r\n]+$'), '');
    if (!_printable.hasMatch(s)) throw FormatException('non-printable', input);
    if (!s.toLowerCase().startsWith('buffer://')) {
      throw FormatException('not a buffer:// link', input);
    }
    var rest = s.substring('buffer://'.length);
    String? fragment;
    final hash = rest.indexOf('#');
    if (hash >= 0) {
      fragment = rest.substring(hash + 1);
      rest = rest.substring(0, hash);
    }
    if (rest.contains('?') || rest.contains('@')) {
      throw FormatException('query/userinfo not allowed', input);
    }
    final slash = rest.indexOf('/');
    if (slash < 0) throw FormatException('missing namespace', input);
    final authority = rest.substring(0, slash);
    final ns = rest.substring(slash + 1);
    if (!namespaceNameRe.hasMatch(ns)) {
      throw FormatException('invalid namespace', input);
    }
    final address = ServerAddress.parse(authority);
    String? fp;
    if (fragment != null) {
      if (fragment.isEmpty) throw FormatException('empty fragment', input);
      for (final pair in fragment.split('&')) {
        final eq = pair.indexOf('=');
        if (eq <= 0) throw FormatException('bad fragment parameter', input);
        final k = pair.substring(0, eq);
        final val = pair.substring(eq + 1);
        if (k == 'fp') {
          if (fp != null) throw FormatException('duplicate fp', input);
          if (!_hex64Re.hasMatch(val)) throw FormatException('bad fp', input);
          fp = val.toLowerCase();
        }
      }
    }
    return ConnectLink(address: address, namespace: ns, certSha256Hex: fp);
  }

  static ConnectLink? tryParse(String s) {
    try {
      return ConnectLink.parse(s);
    } on FormatException {
      return null;
    }
  }

  /// Canonical form (spec §9.1).
  @override
  String toString() => 'buffer://$address/$namespace'
      '${certSha256Hex == null ? '' : '#fp=${certSha256Hex!.toUpperCase()}'}';

  @override
  bool operator ==(Object other) =>
      other is ConnectLink &&
      other.address == address &&
      other.namespace == namespace &&
      other.certSha256Hex == certSha256Hex;

  @override
  int get hashCode => Object.hash(address, namespace, certSha256Hex);
}
