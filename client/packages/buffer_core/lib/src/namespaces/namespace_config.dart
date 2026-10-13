import '../crypto/connect_link.dart';

/// Namespace accent colors (design/DESIGN.md §2.1).
enum NamespaceColor { indigo, teal, amber, rose, violet, green, sky, slate }

/// Deterministic default color from the namespace name.
NamespaceColor defaultColorFor(String name) {
  var h = 0;
  for (final c in name.codeUnits) {
    h = (h * 31 + c) & 0x7fffffff;
  }
  return NamespaceColor.values[h % NamespaceColor.values.length];
}

/// One namespace known to this client (README §7.3).
class NamespaceConfig {
  const NamespaceConfig({
    required this.id,
    required this.address,
    required this.name,
    required this.label,
    required this.color,
    this.pinnedCertSha256,
    this.deviceName,
    this.lastUsedAt,
  });

  final String id;
  final ServerAddress address;
  final String name;
  final String label;
  final NamespaceColor color;

  /// Lowercase hex SHA-256 of the pinned leaf certificate; null = CA-validated.
  final String? pinnedCertSha256;
  final String? deviceName;
  final DateTime? lastUsedAt;

  String get host => address.host;
  int get port => address.port;

  /// `name · host` subtitle.
  String get subtitle => '$name · ${address.host}';

  /// 1–2 letters for the avatar.
  String get initials {
    final words =
        label.trim().split(RegExp(r'[\s._-]+')).where((w) => w.isNotEmpty).toList();
    if (words.isEmpty) return '?';
    if (words.length == 1) {
      return words.first.characters(1).toUpperCase();
    }
    return (words[0].characters(1) + words[1].characters(1)).toUpperCase();
  }

  bool sameTarget(NamespaceConfig o) => o.address == address && o.name == name;

  /// [clearPin] drops [pinnedCertSha256] (switch to CA validation); it wins
  /// over a [pinnedCertSha256] passed in the same call.
  NamespaceConfig copyWith({
    String? label,
    NamespaceColor? color,
    String? pinnedCertSha256,
    bool clearPin = false,
    String? deviceName,
    DateTime? lastUsedAt,
  }) =>
      NamespaceConfig(
        id: id,
        address: address,
        name: name,
        label: label ?? this.label,
        color: color ?? this.color,
        pinnedCertSha256:
            clearPin ? null : (pinnedCertSha256 ?? this.pinnedCertSha256),
        deviceName: deviceName ?? this.deviceName,
        lastUsedAt: lastUsedAt ?? this.lastUsedAt,
      );

  Map<String, dynamic> toJson() => {
        'id': id,
        'host': address.host,
        'port': address.port,
        'name': name,
        'label': label,
        'color': color.name,
        if (pinnedCertSha256 != null) 'pin': pinnedCertSha256,
        if (deviceName != null) 'device_name': deviceName,
        if (lastUsedAt != null) 'last_used': lastUsedAt!.millisecondsSinceEpoch,
      };

  factory NamespaceConfig.fromJson(Map<String, dynamic> j) => NamespaceConfig(
        id: j['id'] as String,
        address: ServerAddress(j['host'] as String, j['port'] as int),
        name: j['name'] as String,
        label: j['label'] as String,
        color: NamespaceColor.values.firstWhere((c) => c.name == j['color'],
            orElse: () => NamespaceColor.indigo),
        pinnedCertSha256: j['pin'] as String?,
        deviceName: j['device_name'] as String?,
        lastUsedAt: j['last_used'] == null
            ? null
            : DateTime.fromMillisecondsSinceEpoch(j['last_used'] as int,
                isUtc: true),
      );
}

extension on String {
  /// First [n] user-perceived characters (surrogate-pair safe enough for
  /// labels).
  String characters(int n) {
    final runes = this.runes.take(n);
    return String.fromCharCodes(runes);
  }
}
