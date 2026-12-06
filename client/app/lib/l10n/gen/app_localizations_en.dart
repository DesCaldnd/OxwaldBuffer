// ignore: unused_import
import 'package:intl/intl.dart' as intl;
import 'app_localizations.dart';

// ignore_for_file: type=lint

/// The translations for English (`en`).
class AppLocalizationsEn extends AppLocalizations {
  AppLocalizationsEn([String locale = 'en']) : super(locale);

  @override
  String get appTitle => 'OxwaldBuffer';

  @override
  String s10VerifyBody(String device) {
    return 'Compare this fingerprint with the one “$device” shows under “Devices”. If it doesn’t match, revoke access.';
  }

  @override
  String s10VerifyTheirs(String device) {
    return 'Fingerprint of “$device”';
  }

  @override
  String get s10VerifyMine => 'This device’s fingerprint';

  @override
  String s10EpochShort(int epoch, String date) {
    return 'Epoch $epoch · $date';
  }

  @override
  String get s11LabelTitle => 'Namespace name';

  @override
  String get s11NotFound => 'Namespace not found';

  @override
  String get s12HotkeyChange => 'Change shortcut';

  @override
  String get s12HotkeyCancel => 'Esc to cancel';

  @override
  String s10DevicesCount(int total, int online) {
    String _temp0 = intl.Intl.pluralLogic(
      total,
      locale: localeName,
      other: '$total devices',
      one: '$total device',
    );
    return '$_temp0 · $online online';
  }

  @override
  String get actionPush => 'Send';

  @override
  String get actionPushHint => 'Send my clipboard';

  @override
  String get actionPushHintShort => 'Send mine';

  @override
  String get actionPull => 'Copy';

  @override
  String get actionPullHint => 'Get shared';

  @override
  String get actionPushing => 'Sending…';

  @override
  String get actionPulling => 'Receiving…';

  @override
  String get clipShared => 'Shared clipboard';

  @override
  String get clipLocal => 'My clipboard now';

  @override
  String get clipEmptyTitle => 'Shared clipboard is empty';

  @override
  String get clipEmpty => 'Copy something on this device and press “Send”.';

  @override
  String get clipKindText => 'Text';

  @override
  String get clipKindImage => 'Image';

  @override
  String get clipDecryptError => 'Could not decrypt';

  @override
  String get errorDecrypt =>
      'Could not decrypt. The key may be outdated — log in again.';

  @override
  String clipEpoch(int epoch) {
    return 'E2E · epoch $epoch';
  }

  @override
  String clipChars(int count) {
    return '$count chars';
  }

  @override
  String get fromCache => 'from cache';

  @override
  String get statusOnline => 'Connected · E2E';

  @override
  String get statusReconnecting => 'Reconnecting…';

  @override
  String get statusConnecting => 'Connecting…';

  @override
  String get statusOffline => 'Offline';

  @override
  String get statusWaitingKey => 'Waiting for key';

  @override
  String statusPausedUntil(String time) {
    return 'Paused until $time';
  }

  @override
  String get statusNeedsLogin => 'Login required';

  @override
  String get statusCertChanged => 'Certificate changed';

  @override
  String toastPushed(String ns) {
    return 'Sent to “$ns”';
  }

  @override
  String get toastQueued => 'Offline — the clip will be sent later';

  @override
  String get toastPulled => 'Copied to clipboard';

  @override
  String toastReceived(String device) {
    return 'Received from $device';
  }

  @override
  String toastKeyServed(String device) {
    return '$device joined, key delivered';
  }

  @override
  String get toastPushFailed => 'Could not send';

  @override
  String get toastRetry => 'Retry';

  @override
  String get toastLocalEmpty => 'System clipboard is empty';

  @override
  String get toastClipboardReadFailed =>
      'Couldn\'t read the system clipboard — try again';

  @override
  String toastPausedUntil(String time) {
    return 'Sync paused until $time';
  }

  @override
  String get toastResume => 'Resume';

  @override
  String get errorAuth => 'Wrong password or namespace name';

  @override
  String errorRateLimit(String time) {
    return 'Too many attempts. Retry in $time';
  }

  @override
  String errorTooLarge(String size, String max) {
    return 'File too large: $size (max $max)';
  }

  @override
  String get errorGeneric => 'Something went wrong';

  @override
  String get errorServerUnavailable => 'Server unavailable.';

  @override
  String get errorServerUnavailableHint =>
      'Check the address and port, and that buffer-server is running.';

  @override
  String get errorProtocol => 'Unsupported protocol version';

  @override
  String get errorCertChanged => 'Server certificate changed';

  @override
  String get errorCertChangedHint =>
      'Connection blocked: the certificate fingerprint does not match the pinned one.';

  @override
  String get errorDuplicate => 'This namespace is already added';

  @override
  String get errorTooManyDevices => 'Device limit of the namespace reached';

  @override
  String get errorInvalidAddress => 'Enter an address like host:port';

  @override
  String get errorInvalidNamespace =>
      'Name: lowercase latin letters, digits, . _ -';

  @override
  String get errorPasswordEmpty => 'Enter the password';

  @override
  String get bannerOffline => 'No connection.';

  @override
  String get bannerOfflineHint =>
      '“Send” will deliver the clip when the connection is back.';

  @override
  String get bannerUnverified => 'Unverified device detected.';

  @override
  String get bannerUnverifiedHint =>
      'Its key is not signed with the namespace password — the server may be substituting it.';

  @override
  String get bannerQueued => 'Clip queued for sending';

  @override
  String get welcomeTitle => 'Shared clipboard';

  @override
  String get welcomeBody =>
      'Copy on one device — paste on another. To start, connect to a namespace on your server.';

  @override
  String get welcomeBodyShort => 'Copy on one device — paste on another.';

  @override
  String get welcomeE2e =>
      'End-to-end AES-256 encryption, the server sees nothing';

  @override
  String get welcomeE2eShort => 'End-to-end AES-256 encryption';

  @override
  String get welcomeMedia => 'Text and images up to 20 MB';

  @override
  String get welcomeMediaShort => 'Text and images';

  @override
  String welcomeHotkeys(String copy, String paste) {
    return 'Works with plain $copy / $paste';
  }

  @override
  String get welcomePlatforms => 'Phone, Mac, Windows, Linux';

  @override
  String get addNamespace => 'Add namespace';

  @override
  String get quickActionNoNamespace => 'Add a namespace in Buffer first';

  @override
  String get addShort => 'Add';

  @override
  String get howToServer => 'How to run your own server';

  @override
  String get newNamespace => 'New namespace';

  @override
  String get stepServer => 'Server';

  @override
  String get stepPassword => 'Password';

  @override
  String get fieldServer => 'Server address';

  @override
  String get fieldServerHint =>
      'or paste a buffer://… link from the server log';

  @override
  String get linkPinned => 'Certificate fingerprint from the link is pinned';

  @override
  String get fieldNamespace => 'Namespace name';

  @override
  String get fieldNamespaceHint => 'As configured on the server';

  @override
  String get fieldLabel => 'Display name';

  @override
  String get optional => 'optional';

  @override
  String get fieldColor => 'Color';

  @override
  String get scanQr => 'Scan QR';

  @override
  String get next => 'Next';

  @override
  String get back => 'Back';

  @override
  String get cancel => 'Cancel';

  @override
  String get retry => 'Retry';

  @override
  String get close => 'Close';

  @override
  String get checkingServer => 'Checking server…';

  @override
  String get tofuTitle => 'Self-signed certificate';

  @override
  String tofuBody(String host) {
    return 'Server $host uses a certificate the system does not trust. Compare the fingerprint with the output of docker compose exec buffer /buffer-server fingerprint on the server.';
  }

  @override
  String get tofuNote =>
      'The fingerprint will be saved. If the server certificate changes, the connection will be blocked.';

  @override
  String get tofuTrust => 'Trust this server';

  @override
  String get fieldPassword => 'Namespace password';

  @override
  String get fieldNewPassword => 'New password';

  @override
  String get fieldDeviceName => 'This device name';

  @override
  String get fieldDeviceNameHint =>
      'Other members of the namespace will see it';

  @override
  String get passwordNote =>
      'The password is never sent to the server. The login key and the device confirmation key are derived from it on this device.';

  @override
  String get login => 'Log in';

  @override
  String get later => 'Later';

  @override
  String loginWithCountdown(String time) {
    return 'Log in · $time';
  }

  @override
  String get phaseDeriving => 'Deriving key (Argon2id)…';

  @override
  String get phaseLoggingIn => 'Logging in…';

  @override
  String get phaseFetchingKey => 'Getting the encryption key…';

  @override
  String get tooManyAttempts => 'Too many attempts.';

  @override
  String retryIn(String time) {
    return 'Retry in $time';
  }

  @override
  String get tabBuffer => 'Clipboard';

  @override
  String get tabHistory => 'History';

  @override
  String get tabDevices => 'Devices';

  @override
  String get tabSettings => 'Settings';

  @override
  String get namespacesCaption => 'Namespaces';

  @override
  String get namespaces => 'Namespaces';

  @override
  String get manageNamespaces => 'Manage namespaces';

  @override
  String autoSyncOn(String copy, String paste) {
    return 'Auto sync $copy / $paste is on';
  }

  @override
  String get autoSyncOff => 'Auto sync is off';

  @override
  String get autoSendChip => 'Auto-send on';

  @override
  String get autoReceiveChip => 'Auto-receive to';

  @override
  String localClipboard(String kind) {
    return 'My clipboard now · $kind';
  }

  @override
  String get localSent => 'Sent';

  @override
  String get localEmpty => 'System clipboard is empty';

  @override
  String get waitingTitle => 'Waiting for the encryption key';

  @override
  String waitingBody(String ns) {
    return 'Open OxwaldBuffer on any other device in “$ns” — the key will be delivered automatically via a secure Diffie–Hellman exchange.';
  }

  @override
  String get waitingFingerprint => 'This device fingerprint';

  @override
  String get waitingWhy => 'Why is this needed?';

  @override
  String get waitingWhyBody =>
      'Clipboard content is encrypted with a key the server does not have. A new device receives it only from another of your devices, which verifies that you know the namespace password.';

  @override
  String get waitingRequest => 'Request the key again';

  @override
  String get historyTitle => 'History';

  @override
  String historyCount(int count) {
    return 'last $count';
  }

  @override
  String get historySearch => 'Search history';

  @override
  String get historySearchShort => 'Search';

  @override
  String get historyToday => 'Today';

  @override
  String get historyYesterday => 'Yesterday';

  @override
  String get historyEarlier => 'Earlier';

  @override
  String get historyCurrent => 'Current';

  @override
  String get historyEmpty => 'History is empty';

  @override
  String historyEmptyHint(String ns) {
    return 'Clips sent by members of “$ns” will appear here.';
  }

  @override
  String get historyNoMatches => 'Nothing found';

  @override
  String get historyCopy => 'Copy to clipboard';

  @override
  String get historyMakeCurrent => 'Make current';

  @override
  String get historySaveImage => 'Save image';

  @override
  String get historyOpen => 'Open';

  @override
  String get historyDeleteAll => 'Delete for everyone';

  @override
  String get historyUploading => 'Sending…';

  @override
  String get historyUploadFailed => 'Not sent';

  @override
  String get deleteConfirmTitle => 'Delete for everyone?';

  @override
  String get deleteConfirmBody =>
      'The clip will disappear from the history on all devices of the namespace.';

  @override
  String get delete => 'Delete';

  @override
  String get thisDevice => 'This computer';

  @override
  String get thisDeviceBadge => 'This device';

  @override
  String imageDims(int w, int h) {
    return 'Image · $w×$h';
  }

  @override
  String get clipText => 'Text';

  @override
  String get clipImage => 'Image';

  @override
  String get metaFrom => 'From';

  @override
  String get metaWhen => 'When';

  @override
  String get metaSize => 'Size';

  @override
  String get metaResolution => 'Resolution';

  @override
  String get metaEncryption => 'Encryption';

  @override
  String metaEncryptionValue(int epoch) {
    return 'AES-256-GCM · epoch $epoch';
  }

  @override
  String get save => 'Save';

  @override
  String get saved => 'Saved';

  @override
  String get devicesTitle => 'Devices';

  @override
  String devicesTitleNs(String ns) {
    return 'Devices · $ns';
  }

  @override
  String get encTitle => 'End-to-end encryption AES-256-GCM';

  @override
  String get encTitleShort => 'E2E AES-256-GCM';

  @override
  String encEpoch(int epoch) {
    return 'Key epoch: $epoch';
  }

  @override
  String encEpochRotated(int epoch, String date) {
    return 'Key epoch: $epoch · last rotation $date';
  }

  @override
  String get rotateKey => 'Rotate key';

  @override
  String get rotateConfirmTitle => 'Rotate the encryption key?';

  @override
  String get rotateConfirmBody =>
      'A new key epoch will be created and sent to all verified devices. Old clips stay readable.';

  @override
  String devicesCount(int total, int online) {
    return '$total devices · $online online';
  }

  @override
  String get deviceOnline => 'online';

  @override
  String deviceLastSeen(String ago) {
    return 'seen $ago';
  }

  @override
  String get deviceUnverified => 'Not verified by password';

  @override
  String get deviceUnverifiedHint => 'The key is not shared with this device';

  @override
  String get deviceNeedsLogin => 'Needs to log in again';

  @override
  String get deviceRename => 'Rename';

  @override
  String get deviceVerify => 'Compare fingerprint';

  @override
  String get deviceRevoke => 'Revoke access';

  @override
  String revokeTitle(String device) {
    return 'Revoke “$device”?';
  }

  @override
  String revokeBody(String ns) {
    return 'The device will lose access to “$ns”, and the encryption key will be replaced on all other devices. If the device was stolen, also change the namespace password on the server.';
  }

  @override
  String get revoke => 'Revoke';

  @override
  String get rename => 'Rename';

  @override
  String get renameTitle => 'New device name';

  @override
  String nsSettingsTitle(String ns) {
    return '“$ns” settings';
  }

  @override
  String get nsSection => 'Namespace';

  @override
  String get nsLabel => 'Name';

  @override
  String get nsColor => 'Color';

  @override
  String get nsServer => 'Server';

  @override
  String get nsServerName => 'Name on server';

  @override
  String get nsCert => 'Certificate (SHA-256)';

  @override
  String get nsCertPinned => 'Pinned';

  @override
  String get nsCertCa => 'Verified by system';

  @override
  String get nsThisDevice => 'This device';

  @override
  String get sessionSection => 'Session';

  @override
  String get logout => 'Log out';

  @override
  String get logoutHint =>
      'Device keys are kept; the password is needed to log in';

  @override
  String get removeNs => 'Remove namespace from this device';

  @override
  String get removeNsHint => 'Erases keys, tokens and history cache';

  @override
  String removeConfirmTitle(String ns) {
    return 'Remove “$ns” from this device?';
  }

  @override
  String get removeConfirmBody =>
      'The device will be revoked and its keys and cache erased. You will need the password to come back.';

  @override
  String get remove => 'Remove';

  @override
  String get settingsTitle => 'Settings';

  @override
  String get settingsSubtitle => 'Apply to all namespaces';

  @override
  String get setSync => 'Sync';

  @override
  String get setLocalDelivery => 'Local network delivery';

  @override
  String get setLocalDeliveryHint =>
      'Clips and files go straight to nearby devices on the same Wi‑Fi — even without the server';

  @override
  String get setSendTelemetry => 'Send error reports and metrics';

  @override
  String get setSendTelemetryHint =>
      'Crashes, errors and performance metrics go to your Buffer server. Never clipboard contents or file names.';

  @override
  String devicesNearby(int n) {
    return 'Nearby on the local network: $n';
  }

  @override
  String get setBluetoothDelivery => 'Bluetooth';

  @override
  String setBluetoothDeliveryHint(String size) {
    return 'Text and small files (up to $size) go to nearby devices over Bluetooth when there is no shared network';
  }

  @override
  String get setBluetoothDenied =>
      'No Bluetooth permission — allow it in the system settings';

  @override
  String get setBluetoothOff => 'Bluetooth is off';

  @override
  String devicesNearbyBluetooth(int n) {
    return 'Nearby via Bluetooth: $n';
  }

  @override
  String get setAutoSend => 'Auto-send on copy';

  @override
  String setAutoSendHint(String copy) {
    return 'Everything you copy ($copy) goes to the shared clipboard';
  }

  @override
  String get setAutoReceive => 'Auto-receive to system clipboard';

  @override
  String setAutoReceiveHint(String paste) {
    return 'New clips are instantly available via $paste';
  }

  @override
  String get setPrefer => 'If the clipboard has both text and image';

  @override
  String get setPreferImage => 'Image';

  @override
  String get setPreferText => 'Text';

  @override
  String get setSkipPasswordManagers => 'Don\'t send from password managers';

  @override
  String get setPause => 'Pause sync';

  @override
  String get setPause5 => '5 m';

  @override
  String get setPause15 => '15 m';

  @override
  String get setPause60 => '1 h';

  @override
  String get setResume => 'Resume';

  @override
  String get setHotkeys => 'Hotkeys';

  @override
  String get hkPush => 'Send to shared';

  @override
  String get hkPull => 'Copy from shared';

  @override
  String get hkShow => 'Show window';

  @override
  String get hkRecording => 'Press a shortcut…';

  @override
  String get setSystem => 'System';

  @override
  String get setLaunchAtLogin => 'Launch at login';

  @override
  String get setNotifications => 'New clip notifications';

  @override
  String get setNotificationsAndroid => 'Notification with a “Copy” button';

  @override
  String get setSound => 'Sound';

  @override
  String get setMinimizeToTray => 'Minimize to tray on close';

  @override
  String get setAppearance => 'Appearance';

  @override
  String get setTheme => 'Theme';

  @override
  String get themeSystem => 'System';

  @override
  String get themeLight => 'Light';

  @override
  String get themeDark => 'Dark';

  @override
  String get setLanguage => 'Language';

  @override
  String get langRu => 'Русский';

  @override
  String get langEn => 'English';

  @override
  String get setStorage => 'Storage';

  @override
  String get setCache => 'History cache';

  @override
  String setCacheHint(String size) {
    return '$size · on this device only';
  }

  @override
  String get clear => 'Clear';

  @override
  String aboutVersion(String version) {
    return 'OxwaldBuffer $version';
  }

  @override
  String aboutProtocol(int v) {
    return 'Protocol v$v · licenses';
  }

  @override
  String get setGeneral => 'General';

  @override
  String get sessionTitle => 'Login required';

  @override
  String sessionTitleNs(String ns) {
    return 'Log in to “$ns” again';
  }

  @override
  String sessionPasswordChanged(String ns) {
    return 'The password of “$ns” was changed by the administrator.';
  }

  @override
  String sessionReused(String ns) {
    return 'The “$ns” session was ended for security reasons: a token was reused.';
  }

  @override
  String sessionEnded(String ns) {
    return 'The “$ns” session has ended. Log in again.';
  }

  @override
  String get sessionRevoked =>
      'This device was revoked. Log in again to register it anew.';

  @override
  String get trayPush => 'Send to shared';

  @override
  String get trayPull => 'Copy from shared';

  @override
  String get trayNamespace => 'Namespace';

  @override
  String get trayAutoSend => 'Auto-send';

  @override
  String get trayAutoReceive => 'Auto-receive';

  @override
  String get trayPause15 => 'Pause for 15 minutes';

  @override
  String get trayOpen => 'Open OxwaldBuffer';

  @override
  String get trayQuit => 'Quit OxwaldBuffer';

  @override
  String get trayEmpty => 'Shared clipboard is empty';

  @override
  String get notifImage => 'Image';

  @override
  String desktopNotifInClipboard(String preview, String paste) {
    return '$preview — already in your clipboard, press $paste';
  }

  @override
  String get timeNow => 'just now';

  @override
  String timeMinutes(int n) {
    return '$n min ago';
  }

  @override
  String timeHours(int n) {
    return '$n h ago';
  }

  @override
  String timeDays(int n) {
    return '$n d ago';
  }

  @override
  String bytesB(String n) {
    return '$n B';
  }

  @override
  String bytesKB(String n) {
    return '$n KB';
  }

  @override
  String bytesMB(String n) {
    return '$n MB';
  }

  @override
  String get toastMadeCurrent => 'Clip is current again';

  @override
  String get toastDeleted => 'Clip deleted everywhere';

  @override
  String get toastRevoked => 'Access revoked';

  @override
  String get toastRenamed => 'Renamed';

  @override
  String get toastRotated => 'Encryption key rotated';

  @override
  String get toastKeyRequested => 'Key requested from other devices';

  @override
  String get toastLoggedOut => 'Signed out of the namespace';

  @override
  String get toastRemoved => 'Namespace removed from this device';

  @override
  String get toastUpdated => 'Saved';

  @override
  String get errorMissingKey => 'No encryption key for this clip';

  @override
  String get showPassword => 'Show password';

  @override
  String get hidePassword => 'Hide password';

  @override
  String get more => 'More';

  @override
  String get s09NotFound => 'This clip is no longer available';

  @override
  String get s09Zoom => 'Zoom';

  @override
  String toastDuplicate(String ns) {
    return 'Already in “$ns”';
  }

  @override
  String get tabFiles => 'Files';

  @override
  String navFilesNew(int n) {
    return '$n new';
  }

  @override
  String bytesGB(String n) {
    return '$n GB';
  }

  @override
  String filesCount(int n) {
    String _temp0 = intl.Intl.pluralLogic(
      n,
      locale: localeName,
      other: '$n files',
      one: '$n file',
    );
    return '$_temp0';
  }

  @override
  String daysCount(int n) {
    String _temp0 = intl.Intl.pluralLogic(
      n,
      locale: localeName,
      other: '$n days',
      one: '$n day',
    );
    return '$_temp0';
  }

  @override
  String get filesTitle => 'Files';

  @override
  String filesTitleNs(String ns) {
    return 'Files · $ns';
  }

  @override
  String filesKeptSub(String ns, String days) {
    return '$ns · kept for $days';
  }

  @override
  String get filesSend => 'Send file';

  @override
  String get filesDropHint => 'or drag files into the window';

  @override
  String get filesStorage => 'Storage';

  @override
  String filesStorageNs(String ns) {
    return 'Storage «$ns»';
  }

  @override
  String filesQuotaOf(String total) {
    return 'of $total';
  }

  @override
  String filesQuotaCaption(String days, String max) {
    return 'Files are kept for $days · up to $max per file · names and content are encrypted';
  }

  @override
  String get filesQuotaLow => 'Almost out of space.';

  @override
  String get filesQuotaLowBody => 'Delete old files or wait until they expire.';

  @override
  String get filesEmpty => 'No files yet';

  @override
  String filesEmptyHint(String ns, String days) {
    return 'Send a file with the button below or via «Share → OxwaldBuffer» in any app. Files are visible to all devices of «$ns» for $days.';
  }

  @override
  String filesEmptyHintDesktop(String ns, String days) {
    return 'Send a file with the button above or drag it into the window. Files are visible to all devices of «$ns» for $days.';
  }

  @override
  String filesExpiresDays(int n) {
    return 'deleted in $n d';
  }

  @override
  String filesExpiresHours(int n) {
    return 'deleted in $n h';
  }

  @override
  String filesInDays(int n) {
    return 'in $n d';
  }

  @override
  String filesInHours(int n) {
    return 'in $n h';
  }

  @override
  String get filesExpired => 'Expired';

  @override
  String filesUploading(String pct, String done, String total) {
    return 'Uploading $pct % · $done of $total';
  }

  @override
  String filesDownloading(String pct, String done, String total) {
    return 'Downloading $pct % · $done of $total';
  }

  @override
  String filesDownloadingLocal(String pct, String done, String total) {
    return 'Downloading over the local network $pct % · $done of $total';
  }

  @override
  String filesPercent(String pct) {
    return '$pct %';
  }

  @override
  String get filesQueued => 'Queued';

  @override
  String filesPaused(String done, String total) {
    return 'Interrupted at $done of $total · resumes when connected';
  }

  @override
  String get filesPausedShort => 'Interrupted · waiting for network';

  @override
  String get filesFailed => 'Failed to send';

  @override
  String get filesDownloadFailed => 'Failed to download';

  @override
  String get filesNoKey => 'No key for this file';

  @override
  String get filesNoKeyName => 'Encrypted file';

  @override
  String filesNoKeyMeta(String epoch, String size) {
    return 'No key for this file · epoch $epoch · $size';
  }

  @override
  String filesNoKeyBody(String epoch) {
    return 'It is encrypted with the key of epoch $epoch, which this device does not have (it was added after the rotation). The key was requested from other devices.';
  }

  @override
  String get filesCorrupted => 'File is corrupted';

  @override
  String get filesCorruptedBody =>
      'The metadata cannot be decrypted. Download is unavailable; the file can be deleted.';

  @override
  String get filesThisPhone => 'This phone';

  @override
  String get filesActionDownload => 'Download';

  @override
  String get filesActionDownloadTo => 'Download to…';

  @override
  String get filesActionOpen => 'Open';

  @override
  String get filesActionReveal => 'Show in folder';

  @override
  String get filesActionResume => 'Resume';

  @override
  String get filesActionRetry => 'Retry';

  @override
  String get filesActionDelete => 'Delete for everyone';

  @override
  String get filesActionDetails => 'Details';

  @override
  String get filesActionShare => 'Share…';

  @override
  String get filesActionCancel => 'Cancel';

  @override
  String get filesActionRemove => 'Remove from list';

  @override
  String filesDeleteTitle(String name) {
    return 'Delete «$name» for everyone?';
  }

  @override
  String filesDeleteBody(String ns) {
    return 'The file will be deleted from the server for all devices of «$ns». Already downloaded copies stay on the devices.';
  }

  @override
  String filesDetailsFrom(String ns, String device) {
    return '$ns · from $device';
  }

  @override
  String get filesMetaSize => 'Size';

  @override
  String get filesMetaSender => 'Sender';

  @override
  String get filesMetaUploaded => 'Uploaded';

  @override
  String get filesMetaExpires => 'Expires';

  @override
  String get filesMetaEncryption => 'Encryption';

  @override
  String get filesMetaSavesTo => 'Will be saved to';

  @override
  String get filesMetaSavedTo => 'Downloaded to';

  @override
  String filesEncryptionValue(String epoch) {
    return 'AES-256-GCM · epoch $epoch · the name is encrypted too';
  }

  @override
  String get filesAskEachTime => 'Asked on download';

  @override
  String filesSavedNote(String path) {
    return 'Downloaded to $path';
  }

  @override
  String filesDropOk(String ns) {
    return 'Release to send to «$ns»';
  }

  @override
  String filesDropPartial(String n, String total) {
    return 'Release to send $n of $total';
  }

  @override
  String get filesDropNo => 'This file cannot be sent';

  @override
  String filesDropSummary(String files, String size, String free) {
    return '$files · $size · $free free';
  }

  @override
  String get filesDropFolder =>
      'Folders are not supported — pack them into an archive';

  @override
  String get filesDropNote =>
      'Active namespace · E2E, file names are encrypted too';

  @override
  String get filesDropTooLargeNote => 'Compress or split the file';

  @override
  String filesDropLogin(String ns) {
    return 'Sign in to «$ns» first';
  }

  @override
  String get filesDropWaitingKey => 'Waiting for the encryption key';

  @override
  String filesDropMore(String n) {
    return '+ $n more';
  }

  @override
  String errorQuota(String ns, String free, String total) {
    return 'Not enough space in «$ns»: $free of $total free';
  }

  @override
  String get filesShareTitle => 'Send to OxwaldBuffer';

  @override
  String get filesShareNamespace => 'Namespace';

  @override
  String get filesShareLogin => 'Sign-in required — open OxwaldBuffer';

  @override
  String filesShareFilesCaption(String files, String size) {
    return '$files · $size';
  }

  @override
  String get filesShareSend => 'Send';

  @override
  String filesShareSendSome(String n, String total) {
    return 'Send $n of $total';
  }

  @override
  String filesShareTooLarge(String size, String max) {
    return '$size · larger than $max, will not be sent';
  }

  @override
  String filesShareQuota(String ns) {
    return 'Not enough space in «$ns».';
  }

  @override
  String filesShareQuotaBody(String free, String total, String need) {
    return '$free of $total free, $need needed.';
  }

  @override
  String filesShareOpenFiles(String ns) {
    return 'Open files of «$ns»';
  }

  @override
  String get filesShareNoNs => 'Add a namespace first';

  @override
  String get filesShareOpenApp => 'Open OxwaldBuffer';

  @override
  String get filesShareAsClip => 'Send as a clip';

  @override
  String get filesShareText =>
      'Text from another app can be sent to the shared clipboard.';

  @override
  String get settingsFiles => 'Files';

  @override
  String get settingsFilesFolder => 'Download folder';

  @override
  String get settingsFilesChange => 'Change';

  @override
  String get settingsFilesAsk => 'Always ask where to save';

  @override
  String get settingsFilesAskHint => '«Download» works like «Download to…»';

  @override
  String get settingsFilesNotify => 'Notify about new files';

  @override
  String get settingsFilesNotifyHint =>
      'Toast in the window, system notification when it is hidden';

  @override
  String toastFileShared(String device, String name) {
    return '$device shared the file $name';
  }

  @override
  String toastFilesShared(int n, String device) {
    String _temp0 = intl.Intl.pluralLogic(
      n,
      locale: localeName,
      other: '$device shared $n files',
      one: '$device shared $n file',
    );
    return '$_temp0';
  }

  @override
  String toastFileSent(String ns) {
    return 'File sent to «$ns»';
  }

  @override
  String toastFilesSending(int n, String ns) {
    String _temp0 = intl.Intl.pluralLogic(
      n,
      locale: localeName,
      other: 'Sending $n files to «$ns»',
      one: 'Sending $n file to «$ns»',
    );
    return '$_temp0';
  }

  @override
  String toastFileDownloaded(String name) {
    return 'Downloaded: $name';
  }

  @override
  String get toastDownloadPaused =>
      'Transfer interrupted — resumes when connected';

  @override
  String get toastFileDeleted => 'File deleted for everyone';

  @override
  String get filesErrorGone => 'The file was deleted or has expired';

  @override
  String get filesErrorCorrupted => 'The file is corrupted and was not saved';

  @override
  String get filesErrorIo => 'Could not read or write the file';

  @override
  String get errorStorageFull => 'The server is out of space';

  @override
  String get filesErrorUnsupported => 'The server does not support files';

  @override
  String get filesErrorInterrupted => 'Connection interrupted. Try again later';

  @override
  String get filesErrorOpen => 'Could not open the file';

  @override
  String notifFileShared(String device, String name, String size) {
    return '$device shared the file $name · $size';
  }

  @override
  String notifFilesShared(int n, String device) {
    String _temp0 = intl.Intl.pluralLogic(
      n,
      locale: localeName,
      other: '$device shared $n files',
      one: '$device shared $n file',
    );
    return '$_temp0';
  }

  @override
  String filesEpoch(String epoch) {
    return 'epoch $epoch';
  }

  @override
  String filesDropFree(String free) {
    return '$free free';
  }

  @override
  String get localConcealed => 'Hidden (password manager)';

  @override
  String get filesRiskyTitle => 'Open this file?';

  @override
  String filesRiskyBody(String name) {
    return '$name can run programs or change settings on this device. Open it only if you trust the sender and expected this file.';
  }

  @override
  String get filesRiskyOpen => 'Open anyway';

  @override
  String get errorWeakParams => 'The server requests unsafe password settings';

  @override
  String get errorWeakParamsHint =>
      'The server asks for Argon2 parameters below the safe minimum, so the password was not used. The server may be misconfigured or malicious — contact its administrator.';

  @override
  String get paramsChangedTitle => 'Password settings changed';

  @override
  String get paramsChangedBody =>
      'The password parameters on the server have changed. This is expected only if the administrator changed the namespace password. Continue?';

  @override
  String get paramsChangedContinue => 'Continue';

  @override
  String get textActionOpenLink => 'Open link';

  @override
  String textActionOpenHost(String host) {
    return 'Open $host';
  }

  @override
  String get textActionCall => 'Call';

  @override
  String textActionCallNumber(String number) {
    return 'Call $number';
  }

  @override
  String get textActionCopyNumber => 'Copy number';

  @override
  String textActionCopyCode(String code) {
    return 'Copy code $code';
  }

  @override
  String get toastCodeCopied => 'Code copied';

  @override
  String get toastNumberCopied => 'Number copied';

  @override
  String get toastOpenFailed => 'Could not open';

  @override
  String get richRendered => 'Rendered';

  @override
  String get richSource => 'Source';

  @override
  String get clipKindHtml => 'HTML';

  @override
  String get clipKindMarkdown => 'Markdown';

  @override
  String get richImageBlocked => 'Image not loaded';

  @override
  String get setSecurity => 'Security';

  @override
  String get setBiometricLock => 'Lock with biometrics';

  @override
  String get setBiometricLockHint =>
      'Fingerprint, face or device password to see the history';

  @override
  String get setBiometricUnavailable =>
      'Unavailable: no biometrics or device password is set up on this device';

  @override
  String get setLockAfter => 'Lock after leaving the app';

  @override
  String get lockImmediately => 'Immediately';

  @override
  String get lock1m => '1 min';

  @override
  String get lock5m => '5 min';

  @override
  String get lock15m => '15 min';

  @override
  String get lockTitle => 'App is locked';

  @override
  String get lockBody =>
      'History and clip contents are hidden. Sync and the tray menu keep working.';

  @override
  String get lockUnlock => 'Unlock';

  @override
  String get lockReason => 'Unlock to see the clipboard';

  @override
  String get lockEnableReason => 'Confirm to turn on the lock';

  @override
  String get lockFailed => 'Authentication failed';

  @override
  String get trayLocked => 'Locked';

  @override
  String durSeconds(int n) {
    return '$n s';
  }

  @override
  String durMinutes(int n) {
    return '$n min';
  }

  @override
  String toastPushedSecret(String ns, String time) {
    return 'Secret sent to “$ns” · disappears in $time';
  }

  @override
  String get toastPushedPlain =>
      'Sent as plain text: too large or not supported by the server';

  @override
  String get toastPushedNotSecret =>
      'Sent as a normal clip: the server does not support secrets';

  @override
  String toastPulledSecret(String time) {
    return 'Copied · clipboard clears in $time';
  }

  @override
  String get toastPinned => 'Pinned for everyone';

  @override
  String get toastUnpinned => 'Unpinned';

  @override
  String errorTooManyPinned(int max) {
    return 'You can pin at most $max clips — unpin one first';
  }

  @override
  String get errorPinningUnsupported => 'The server does not support pinning';

  @override
  String get pinAction => 'Pin';

  @override
  String get unpinAction => 'Unpin';

  @override
  String get historyPinned => 'Pinned';

  @override
  String get pinnedHint => 'Pinned: never evicted from the history';

  @override
  String get actionPushSecret => 'Send as secret';

  @override
  String actionPushSecretHint(String time) {
    return 'Disappears from every device in $time';
  }

  @override
  String get actionPushMore => 'Long press for more send options';

  @override
  String get secretBadge => 'Secret';

  @override
  String secretExpiresIn(String time) {
    return 'disappears in $time';
  }

  @override
  String get secretReveal => 'Tap to reveal';

  @override
  String get secretHide => 'Hide';

  @override
  String get clipSecretPreview => 'Secret clip';

  @override
  String get secretHint =>
      'Self-destructing clip: never saved to disk, hidden from clipboard managers, the clipboard is cleared automatically';

  @override
  String get sigVerified => 'Signed';

  @override
  String get sigUnverified => 'Unsigned';

  @override
  String get sigInvalid => 'Invalid signature';

  @override
  String get sigVerifiedHint =>
      'The sender\'s signature is valid: the content was not altered on the way';

  @override
  String get sigUnverifiedHint =>
      'Cannot be verified: the sender runs a version before 1.4 or its signing key cannot be checked now';

  @override
  String get sigInvalidHint =>
      'The signature does not match: the content may have been tampered with. Never copied automatically';

  @override
  String get bannerSigInvalid => 'Invalid signature.';

  @override
  String get bannerSigInvalidHint =>
      'The clip may have been tampered with by the server or an attacker. It is never copied automatically — check the content before using it.';

  @override
  String get bannerFileSigInvalidHint =>
      'The file may have been tampered with. Do not open it unless you trust the sender.';

  @override
  String get devSigningVerified => 'Signing: key verified';

  @override
  String get devSigningNone => 'Signing: none (version before 1.4)';

  @override
  String get devSigningInvalid => 'Signing key not confirmed by the password';

  @override
  String get devSigningUnverifiable => 'Signing: cannot be checked now';

  @override
  String get bannerSigningInvalid => 'Signing key not confirmed.';

  @override
  String get bannerSigningInvalidHint =>
      'Clips and files of such a device are marked invalid. If you don\'t recognise it, revoke its access.';

  @override
  String get nsInfoTitle => 'Encryption and features';

  @override
  String get nsInfoHint => 'Set by the server administrator; updated live';

  @override
  String get nsInfoHideMetadata => 'Hide metadata';

  @override
  String get nsInfoHideMetadataHint =>
      'The server cannot see clip type and exact size';

  @override
  String get nsInfoRotation => 'Key rotation';

  @override
  String nsInfoRotationEvery(int n) {
    return 'every $n d';
  }

  @override
  String get nsInfoEpoch => 'Current key epoch';

  @override
  String nsInfoEpochValue(int epoch, String age) {
    return '$epoch · created $age';
  }

  @override
  String get nsInfoPinned => 'Pinned clips';

  @override
  String nsInfoPinnedValue(int n) {
    return 'up to $n';
  }

  @override
  String get nsInfoResume => 'Upload resume';

  @override
  String get nsInfoSigning => 'Content signing';

  @override
  String get nsInfoRich => 'Formatted text and secrets';

  @override
  String get nsInfoOn => 'On';

  @override
  String get nsInfoOff => 'Off';

  @override
  String get nsInfoSupported => 'Supported';

  @override
  String get nsInfoUnsupported => 'Not supported';

  @override
  String get nsInfoOldServer =>
      'Server older than 1.2: pinning, secret clips, signatures and upload resume are unavailable';

  @override
  String get setClipboard => 'Clipboard';

  @override
  String get setSendRichText => 'Send formatted text (HTML)';

  @override
  String get setSendRichTextHint =>
      'Plain text if the HTML is too large or the server is old';

  @override
  String get setSendConcealedAsSecret => 'Send as self-destructing';

  @override
  String get setSendConcealedAsSecretHint =>
      'Password manager content is sent as a secret clip';

  @override
  String get setSecretLifetime => 'Sensitive clip lifetime';

  @override
  String get setClearClipboardAfter => 'Clear clipboard after a secret in';

  @override
  String filesPausedResume(String done, String total) {
    return 'Paused at $done of $total · will resume automatically';
  }

  @override
  String get filesPausedResumeShort => 'Paused · will resume';

  @override
  String get filesMetaSignature => 'Signature';

  @override
  String get sigRevoked => 'Revoked device';

  @override
  String get sigRevokedHint =>
      'The signature is valid but the sender device was revoked: its keys may be in someone else\'s hands. Never copied automatically';

  @override
  String get bannerSigRevoked => 'Sent by a revoked device.';

  @override
  String get bannerSigRevokedHint =>
      'The signature is valid, but this device has been revoked — its keys may have been stolen. It is never copied automatically; check the content.';

  @override
  String get sigMissing => 'Signature missing';

  @override
  String get sigMissingHint =>
      'The sender device signs its content, but this one arrived without a signature: it may have been forged or tampered with. Never copied automatically';

  @override
  String get bannerSigMissing => 'Signature missing.';

  @override
  String get bannerSigMissingHint =>
      'The sender device has a signing key, but this clip arrived unsigned — the server or an attacker may have replaced it. It is never copied automatically; check the content.';

  @override
  String get bannerFileSigMissingHint =>
      'The sender device has a signing key, but this file arrived unsigned — the server or an attacker may have replaced it. Do not open it unless you trust the sender.';

  @override
  String get bannerDowngrade =>
      'The server stopped reporting signature support.';

  @override
  String get bannerDowngradeHint =>
      'It supported signatures (1.2) before. Clips from devices with signing keys that arrive unsigned are marked and never copied automatically. Check with the server administrator.';

  @override
  String get bannerFileSigRevokedHint =>
      'The file is signed by a revoked device. Do not open it unless you trust the sender.';

  @override
  String get toastUntrustedNotCopied =>
      'Not copied: the latest clip\'s signature cannot be trusted. Open it to check';

  @override
  String get toastQueuedSecretDropped =>
      'The secret was not sent: the server no longer supports secret clips';

  @override
  String get notifLockedBody => 'New clip';

  @override
  String get quickActionLocked => 'Unlock OxwaldBuffer to copy the clip';

  @override
  String get accountTab => 'Account';

  @override
  String get accountSignIn => 'Sign in to OxwaldPass';

  @override
  String get accountUsePass => 'Open OxwaldPass';

  @override
  String get accountUsePassword => 'Sign in with password';

  @override
  String get accountUsePasskey => 'Use a passkey';

  @override
  String get accountUseQr => 'Sign in with QR code';

  @override
  String get accountQrHelp =>
      'Scan the code with another device and approve this sign-in.';

  @override
  String get accountIdentifier => 'Username or email';

  @override
  String get accountPassword => 'Password';

  @override
  String get accountTotp => 'Two-factor code';

  @override
  String get accountSignOut => 'Sign out';

  @override
  String get accountNotifyClips => 'Notify about new clips';

  @override
  String get accountVault => 'Sync preferences with OxwaldVault';

  @override
  String get accountVaultKey => 'Recovery key';

  @override
  String get accountVaultHelp =>
      'Keep this key and enter it on other devices to sync notification preferences.';

  @override
  String get accountVaultFailed =>
      'OxwaldVault could not open your preferences with this key.';

  @override
  String get accountFileHandedOff =>
      'Opened the transfer app with the selected file';

  @override
  String get accountGroups => 'Spaces';

  @override
  String get accountHideSpace => 'Remove from this device';

  @override
  String get accountShowSpace => 'Restore on this device';

  @override
  String get accountHiddenSpace => 'Removed from this device';

  @override
  String get accountCreateFamily => 'Create a family';

  @override
  String get accountCreateTeam => 'Create a team';

  @override
  String get accountPersonal => 'Personal';

  @override
  String get accountUnavailable =>
      'Could not connect to OxwaldPass. Try again.';

  @override
  String get accountDeviceRevoked =>
      'Device access was revoked. Sign in again to register this device.';

  @override
  String get accountPassUnavailable =>
      'Open the installed OxwaldPass app and try again.';

  @override
  String get accountPasskeyUnavailable =>
      'A passkey is unavailable on this device.';

  @override
  String get accountInvalidCredentials =>
      'Check your sign-in details and two-factor code.';

  @override
  String get accountDenied => 'Sign-in was denied.';

  @override
  String get accountExpired => 'The sign-in code expired. Request a new code.';
}
