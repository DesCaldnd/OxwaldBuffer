/// Session lifecycle types shared by AuthManager and the UI.
library;

enum SessionStatus {
  /// No identity/session for this namespace yet.
  signedOut,

  /// Logged in with a usable refresh token.
  active,

  /// Password login required (S13).
  needsPassword,

  /// This device was revoked; next login creates a new identity.
  revoked,
}

enum SessionEndReason {
  passwordChanged,
  refreshReused,
  refreshInvalid,
  sessionRevoked,
  namespaceRemoved,
  loggedOut,
  superseded,
  deviceRevoked,
}

class SessionState {
  const SessionState(this.status, [this.reason]);
  final SessionStatus status;
  final SessionEndReason? reason;

  @override
  bool operator ==(Object other) =>
      other is SessionState && other.status == status && other.reason == reason;

  @override
  int get hashCode => Object.hash(status, reason);

  @override
  String toString() => 'SessionState($status, $reason)';
}

/// Thrown when an operation needs a session that has ended.
class SessionEndedException implements Exception {
  SessionEndedException(this.reason);
  final SessionEndReason? reason;
  @override
  String toString() => 'SessionEndedException($reason)';
}

class UnsupportedProtocolException implements Exception {
  UnsupportedProtocolException(this.serverVersion);
  final int serverVersion;
  @override
  String toString() => 'UnsupportedProtocolException(server speaks $serverVersion)';
}

/// Progress of the login flow (S04a).
enum LoginPhase { derivingKey, loggingIn, fetchingKey }
