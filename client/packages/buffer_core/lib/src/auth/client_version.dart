/// Client version reporting (CONTRACT.md §13.5).
library;

/// Version of the protocol implementation in this core. Reported as
/// `client_version` when the app's own version is lower (the core decides
/// what the device can read: rich text, sensitive and opaque clips).
const coreClientVersion = '1.6.0';

/// Minimal semantic version (major.minor.patch, optional pre-release and
/// build metadata). A pre-release sorts before its release.
class SemVer implements Comparable<SemVer> {
  const SemVer(this.major, this.minor, this.patch, [this.preRelease = '']);

  final int major;
  final int minor;
  final int patch;

  /// Pre-release label ("beta.1"); empty for a release.
  final String preRelease;

  static final _re = RegExp(
      r'^v?(0|[1-9]\d*)\.(0|[1-9]\d*)\.(0|[1-9]\d*)(?:-([0-9A-Za-z.-]+))?(?:\+[0-9A-Za-z.-]+)?$');

  /// Parses "1.4.0", "1.4.0+5", "1.5.0-beta.1"; null when unparseable.
  static SemVer? tryParse(String s) {
    final m = _re.firstMatch(s.trim());
    if (m == null) return null;
    final parts = [for (var i = 1; i <= 3; i++) int.tryParse(m.group(i)!)];
    if (parts.contains(null)) return null;
    return SemVer(parts[0]!, parts[1]!, parts[2]!, m.group(4) ?? '');
  }

  @override
  int compareTo(SemVer o) {
    for (final d in [major - o.major, minor - o.minor, patch - o.patch]) {
      if (d != 0) return d.sign;
    }
    if (preRelease == o.preRelease) return 0;
    if (preRelease.isEmpty) return 1;
    if (o.preRelease.isEmpty) return -1;
    return preRelease.compareTo(o.preRelease).sign;
  }

  bool operator >=(SemVer o) => compareTo(o) >= 0;

  @override
  bool operator ==(Object other) => other is SemVer && compareTo(other) == 0;

  @override
  int get hashCode => Object.hash(major, minor, patch, preRelease);

  @override
  String toString() =>
      '$major.$minor.$patch${preRelease.isEmpty ? '' : '-$preRelease'}';
}

/// `client_version` to report for an app of version [appVersion]: the app
/// version when it is at least [coreClientVersion], otherwise the core's.
String reportedClientVersion(String appVersion) {
  final app = SemVer.tryParse(appVersion);
  final core = SemVer.tryParse(coreClientVersion)!;
  return app != null && app >= core ? appVersion : coreClientVersion;
}
