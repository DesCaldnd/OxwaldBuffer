// ignore: unused_import
import 'package:intl/intl.dart' as intl;
import 'app_localizations.dart';

// ignore_for_file: type=lint

/// The translations for Russian (`ru`).
class AppLocalizationsRu extends AppLocalizations {
  AppLocalizationsRu([String locale = 'ru']) : super(locale);

  @override
  String get appTitle => 'OxwaldBuffer';

  @override
  String s10VerifyBody(String device) {
    return 'Сравните отпечаток с тем, что показывает «$device» в разделе «Устройства». Если он не совпадает — отзовите доступ.';
  }

  @override
  String s10VerifyTheirs(String device) {
    return 'Отпечаток «$device»';
  }

  @override
  String get s10VerifyMine => 'Отпечаток этого устройства';

  @override
  String s10EpochShort(int epoch, String date) {
    return 'Эпоха $epoch · $date';
  }

  @override
  String get s11LabelTitle => 'Название неймспейса';

  @override
  String get s11NotFound => 'Неймспейс не найден';

  @override
  String get s12HotkeyChange => 'Изменить сочетание';

  @override
  String get s12HotkeyCancel => 'Esc — отмена';

  @override
  String s10DevicesCount(int total, int online) {
    String _temp0 = intl.Intl.pluralLogic(
      total,
      locale: localeName,
      other: '$total устройства',
      many: '$total устройств',
      few: '$total устройства',
      one: '$total устройство',
    );
    return '$_temp0 · $online в сети';
  }

  @override
  String get actionPush => 'Вставить';

  @override
  String get actionPushHint => 'Отправить мой буфер';

  @override
  String get actionPushHintShort => 'Отправить мой';

  @override
  String get actionPull => 'Скопировать';

  @override
  String get actionPullHint => 'Забрать общий';

  @override
  String get actionPushing => 'Отправка…';

  @override
  String get actionPulling => 'Получение…';

  @override
  String get clipShared => 'Общий буфер';

  @override
  String get clipLocal => 'Мой буфер сейчас';

  @override
  String get clipEmptyTitle => 'Общий буфер пуст';

  @override
  String get clipEmpty =>
      'Скопируйте что-нибудь на этом устройстве и нажмите «Вставить».';

  @override
  String get clipKindText => 'Текст';

  @override
  String get clipKindImage => 'Изображение';

  @override
  String get clipDecryptError => 'Не удалось расшифровать';

  @override
  String get errorDecrypt =>
      'Не удалось расшифровать. Возможно, ключ устарел — войдите снова.';

  @override
  String clipEpoch(int epoch) {
    return 'E2E · эпоха $epoch';
  }

  @override
  String clipChars(int count) {
    return '$count симв.';
  }

  @override
  String get fromCache => 'из кэша';

  @override
  String get statusOnline => 'Подключено · E2E';

  @override
  String get statusReconnecting => 'Переподключение…';

  @override
  String get statusConnecting => 'Подключение…';

  @override
  String get statusOffline => 'Нет сети';

  @override
  String get statusWaitingKey => 'Ожидание ключа';

  @override
  String statusPausedUntil(String time) {
    return 'Пауза до $time';
  }

  @override
  String get statusNeedsLogin => 'Требуется вход';

  @override
  String get statusCertChanged => 'Сертификат изменился';

  @override
  String toastPushed(String ns) {
    return 'Отправлено в «$ns»';
  }

  @override
  String get toastQueued => 'Нет связи — клип отправится позже';

  @override
  String get toastPulled => 'Скопировано в буфер обмена';

  @override
  String toastReceived(String device) {
    return 'Получено от $device';
  }

  @override
  String toastKeyServed(String device) {
    return '$device присоединился, ключ передан';
  }

  @override
  String get toastPushFailed => 'Не удалось отправить';

  @override
  String get toastRetry => 'Повторить';

  @override
  String get toastLocalEmpty => 'Системный буфер пуст';

  @override
  String get toastClipboardReadFailed =>
      'Не удалось прочитать системный буфер — попробуйте ещё раз';

  @override
  String toastPausedUntil(String time) {
    return 'Синхронизация на паузе до $time';
  }

  @override
  String get toastResume => 'Возобновить';

  @override
  String get errorAuth => 'Неверный пароль или имя неймспейса';

  @override
  String errorRateLimit(String time) {
    return 'Слишком много попыток. Повторите через $time';
  }

  @override
  String errorTooLarge(String size, String max) {
    return 'Слишком большой файл: $size (максимум $max)';
  }

  @override
  String get errorGeneric => 'Что-то пошло не так';

  @override
  String get errorServerUnavailable => 'Сервер недоступен.';

  @override
  String get errorServerUnavailableHint =>
      'Проверьте адрес и порт, и что buffer-server запущен.';

  @override
  String get errorProtocol => 'Неподдерживаемая версия протокола';

  @override
  String get errorCertChanged => 'Сертификат сервера изменился';

  @override
  String get errorCertChangedHint =>
      'Подключение заблокировано: отпечаток сертификата не совпадает с закреплённым.';

  @override
  String get errorDuplicate => 'Этот неймспейс уже добавлен';

  @override
  String get errorTooManyDevices => 'Достигнут лимит устройств в неймспейсе';

  @override
  String get errorInvalidAddress => 'Укажите адрес вида host:port';

  @override
  String get errorInvalidNamespace =>
      'Имя: строчные латинские буквы, цифры, . _ -';

  @override
  String get errorPasswordEmpty => 'Введите пароль';

  @override
  String get bannerOffline => 'Нет соединения.';

  @override
  String get bannerOfflineHint =>
      '«Вставить» отправит клип, когда связь появится.';

  @override
  String get bannerUnverified => 'Обнаружено неподтверждённое устройство.';

  @override
  String get bannerUnverifiedHint =>
      'Его ключ не подписан паролем неймспейса — возможна подмена на сервере.';

  @override
  String get bannerQueued => 'Клип в очереди на отправку';

  @override
  String get welcomeTitle => 'Общий буфер обмена';

  @override
  String get welcomeBody =>
      'Копируйте на одном устройстве — вставляйте на другом. Для начала подключитесь к неймспейсу на вашем сервере.';

  @override
  String get welcomeBodyShort =>
      'Копируйте на одном устройстве — вставляйте на другом.';

  @override
  String get welcomeE2e =>
      'Сквозное шифрование AES-256, сервер не видит данные';

  @override
  String get welcomeE2eShort => 'Сквозное шифрование AES-256';

  @override
  String get welcomeMedia => 'Текст и изображения до 20 МБ';

  @override
  String get welcomeMediaShort => 'Текст и изображения';

  @override
  String welcomeHotkeys(String copy, String paste) {
    return 'Работает с обычными $copy / $paste';
  }

  @override
  String get welcomePlatforms => 'Телефон, Mac, Windows, Linux';

  @override
  String get addNamespace => 'Добавить неймспейс';

  @override
  String get quickActionNoNamespace => 'Сначала добавьте неймспейс в Buffer';

  @override
  String get addShort => 'Добавить';

  @override
  String get howToServer => 'Как поднять свой сервер';

  @override
  String get newNamespace => 'Новый неймспейс';

  @override
  String get stepServer => 'Сервер';

  @override
  String get stepPassword => 'Пароль';

  @override
  String get fieldServer => 'Адрес сервера';

  @override
  String get fieldServerHint =>
      'или вставьте ссылку buffer://… из лога сервера';

  @override
  String get linkPinned => 'Отпечаток сертификата из ссылки закреплён';

  @override
  String get fieldNamespace => 'Имя неймспейса';

  @override
  String get fieldNamespaceHint => 'Как указано в конфиге сервера';

  @override
  String get fieldLabel => 'Название у меня';

  @override
  String get optional => 'необязательно';

  @override
  String get fieldColor => 'Цвет';

  @override
  String get scanQr => 'Сканировать QR';

  @override
  String get next => 'Далее';

  @override
  String get back => 'Назад';

  @override
  String get cancel => 'Отмена';

  @override
  String get retry => 'Повторить';

  @override
  String get close => 'Закрыть';

  @override
  String get checkingServer => 'Проверяем сервер…';

  @override
  String get tofuTitle => 'Самоподписанный сертификат';

  @override
  String tofuBody(String host) {
    return 'Сервер $host использует сертификат, которому система не доверяет. Сверьте отпечаток с выводом docker compose exec buffer /buffer-server fingerprint на сервере.';
  }

  @override
  String get tofuNote =>
      'Отпечаток сохранится. Если сертификат сервера изменится, подключение будет заблокировано.';

  @override
  String get tofuTrust => 'Доверять этому серверу';

  @override
  String get fieldPassword => 'Пароль неймспейса';

  @override
  String get fieldNewPassword => 'Новый пароль';

  @override
  String get fieldDeviceName => 'Имя этого устройства';

  @override
  String get fieldDeviceNameHint => 'Его увидят другие участники неймспейса';

  @override
  String get passwordNote =>
      'Пароль не отправляется на сервер. Из него на устройстве вычисляются ключ входа и ключ подтверждения устройств.';

  @override
  String get login => 'Войти';

  @override
  String get later => 'Позже';

  @override
  String loginWithCountdown(String time) {
    return 'Войти · $time';
  }

  @override
  String get phaseDeriving => 'Вычисляем ключ (Argon2id)…';

  @override
  String get phaseLoggingIn => 'Вход…';

  @override
  String get phaseFetchingKey => 'Получаем ключ шифрования…';

  @override
  String get tooManyAttempts => 'Слишком много попыток.';

  @override
  String retryIn(String time) {
    return 'Повторите через $time';
  }

  @override
  String get tabBuffer => 'Буфер';

  @override
  String get tabHistory => 'История';

  @override
  String get tabDevices => 'Устройства';

  @override
  String get tabSettings => 'Настройки';

  @override
  String get namespacesCaption => 'Неймспейсы';

  @override
  String get namespaces => 'Неймспейсы';

  @override
  String get manageNamespaces => 'Управлять неймспейсами';

  @override
  String autoSyncOn(String copy, String paste) {
    return 'Автосинхронизация $copy / $paste включена';
  }

  @override
  String get autoSyncOff => 'Автосинхронизация выключена';

  @override
  String get autoSendChip => 'Автоотправка по';

  @override
  String get autoReceiveChip => 'Автоприём в';

  @override
  String localClipboard(String kind) {
    return 'Мой буфер сейчас · $kind';
  }

  @override
  String get localSent => 'Отправлено';

  @override
  String get localEmpty => 'Системный буфер пуст';

  @override
  String get waitingTitle => 'Ждём ключ шифрования';

  @override
  String waitingBody(String ns) {
    return 'Откройте OxwaldBuffer на любом другом устройстве в «$ns» — ключ будет передан автоматически через защищённый обмен Диффи–Хеллмана.';
  }

  @override
  String get waitingFingerprint => 'Отпечаток этого устройства';

  @override
  String get waitingWhy => 'Почему это нужно?';

  @override
  String get waitingWhyBody =>
      'Содержимое буфера шифруется ключом, которого нет у сервера. Новое устройство получает его только от другого вашего устройства, которое проверит, что вы знаете пароль неймспейса.';

  @override
  String get waitingRequest => 'Запросить ключ снова';

  @override
  String get historyTitle => 'История';

  @override
  String historyCount(int count) {
    return '$count последних';
  }

  @override
  String get historySearch => 'Поиск по истории';

  @override
  String get historySearchShort => 'Поиск';

  @override
  String get historyToday => 'Сегодня';

  @override
  String get historyYesterday => 'Вчера';

  @override
  String get historyEarlier => 'Ранее';

  @override
  String get historyCurrent => 'Сейчас в общем';

  @override
  String get historyEmpty => 'История пуста';

  @override
  String historyEmptyHint(String ns) {
    return 'Здесь появятся клипы, которые отправляют участники «$ns».';
  }

  @override
  String get historyNoMatches => 'Ничего не найдено';

  @override
  String get historyCopy => 'Скопировать в буфер';

  @override
  String get historyMakeCurrent => 'Сделать текущим';

  @override
  String get historySaveImage => 'Сохранить картинку';

  @override
  String get historyOpen => 'Открыть';

  @override
  String get historyDeleteAll => 'Удалить у всех';

  @override
  String get historyUploading => 'Отправка…';

  @override
  String get historyUploadFailed => 'Не отправлено';

  @override
  String get deleteConfirmTitle => 'Удалить у всех?';

  @override
  String get deleteConfirmBody =>
      'Клип исчезнет из истории на всех устройствах неймспейса.';

  @override
  String get delete => 'Удалить';

  @override
  String get thisDevice => 'Этот компьютер';

  @override
  String get thisDeviceBadge => 'Это устройство';

  @override
  String imageDims(int w, int h) {
    return 'Изображение · $w×$h';
  }

  @override
  String get clipText => 'Текст';

  @override
  String get clipImage => 'Изображение';

  @override
  String get metaFrom => 'От';

  @override
  String get metaWhen => 'Когда';

  @override
  String get metaSize => 'Размер';

  @override
  String get metaResolution => 'Разрешение';

  @override
  String get metaEncryption => 'Шифрование';

  @override
  String metaEncryptionValue(int epoch) {
    return 'AES-256-GCM · эпоха $epoch';
  }

  @override
  String get save => 'Сохранить';

  @override
  String get saved => 'Сохранено';

  @override
  String get devicesTitle => 'Устройства';

  @override
  String devicesTitleNs(String ns) {
    return 'Устройства · $ns';
  }

  @override
  String get encTitle => 'Сквозное шифрование AES-256-GCM';

  @override
  String get encTitleShort => 'E2E AES-256-GCM';

  @override
  String encEpoch(int epoch) {
    return 'Эпоха ключа: $epoch';
  }

  @override
  String encEpochRotated(int epoch, String date) {
    return 'Эпоха ключа: $epoch · последняя ротация $date';
  }

  @override
  String get rotateKey => 'Сменить ключ';

  @override
  String get rotateConfirmTitle => 'Сменить ключ шифрования?';

  @override
  String get rotateConfirmBody =>
      'Будет создана новая эпоха ключа и разослана всем подтверждённым устройствам. Старые клипы останутся доступны.';

  @override
  String devicesCount(int total, int online) {
    return '$total устройств · $online в сети';
  }

  @override
  String get deviceOnline => 'в сети';

  @override
  String deviceLastSeen(String ago) {
    return 'был $ago';
  }

  @override
  String get deviceUnverified => 'Не подтверждено паролем';

  @override
  String get deviceUnverifiedHint => 'Ключ не передаётся этому устройству';

  @override
  String get deviceNeedsLogin => 'Нужен повторный вход';

  @override
  String get deviceRename => 'Переименовать';

  @override
  String get deviceVerify => 'Сверить отпечаток';

  @override
  String get deviceRevoke => 'Отозвать доступ';

  @override
  String revokeTitle(String device) {
    return 'Отозвать «$device»?';
  }

  @override
  String revokeBody(String ns) {
    return 'Устройство потеряет доступ к «$ns», ключ шифрования будет заменён на всех остальных устройствах. Если устройство украдено, также смените пароль неймспейса на сервере.';
  }

  @override
  String get revoke => 'Отозвать';

  @override
  String get rename => 'Переименовать';

  @override
  String get renameTitle => 'Новое имя устройства';

  @override
  String nsSettingsTitle(String ns) {
    return 'Настройки «$ns»';
  }

  @override
  String get nsSection => 'Неймспейс';

  @override
  String get nsLabel => 'Название';

  @override
  String get nsColor => 'Цвет';

  @override
  String get nsServer => 'Сервер';

  @override
  String get nsServerName => 'Имя на сервере';

  @override
  String get nsCert => 'Сертификат (SHA-256)';

  @override
  String get nsCertPinned => 'Закреплён';

  @override
  String get nsCertCa => 'Проверен системой';

  @override
  String get nsThisDevice => 'Это устройство';

  @override
  String get sessionSection => 'Сессия';

  @override
  String get logout => 'Выйти';

  @override
  String get logoutHint =>
      'Ключи устройства сохранятся, для входа нужен пароль';

  @override
  String get removeNs => 'Удалить неймспейс с устройства';

  @override
  String get removeNsHint => 'Стирает ключи, токены и кэш истории';

  @override
  String removeConfirmTitle(String ns) {
    return 'Удалить «$ns» с этого устройства?';
  }

  @override
  String get removeConfirmBody =>
      'Устройство будет отозвано, ключи и кэш стёрты. Чтобы вернуться, понадобится пароль.';

  @override
  String get remove => 'Удалить';

  @override
  String get settingsTitle => 'Настройки';

  @override
  String get settingsSubtitle => 'Применяются ко всем неймспейсам';

  @override
  String get setSync => 'Синхронизация';

  @override
  String get setLocalDelivery => 'Доставка по локальной сети';

  @override
  String get setLocalDeliveryHint =>
      'Клипы и файлы сразу уходят на устройства рядом (та же сеть Wi‑Fi) — даже без сервера';

  @override
  String get setSendTelemetry => 'Отправлять отчёты об ошибках и метрики';

  @override
  String get setSendTelemetryHint =>
      'Сбои, ошибки и метрики скорости уходят на ваш сервер Buffer. Без содержимого буфера и имён файлов.';

  @override
  String devicesNearby(int n) {
    return 'Рядом по локальной сети: $n';
  }

  @override
  String get setBluetoothDelivery => 'Bluetooth';

  @override
  String setBluetoothDeliveryHint(String size) {
    return 'Тексты и небольшие файлы (до $size) уходят на устройства рядом по Bluetooth, когда общей сети нет';
  }

  @override
  String get setBluetoothDenied =>
      'Нет разрешения на Bluetooth — разрешите его в настройках системы';

  @override
  String get setBluetoothOff => 'Bluetooth выключен';

  @override
  String devicesNearbyBluetooth(int n) {
    return 'Рядом по Bluetooth: $n';
  }

  @override
  String get setAutoSend => 'Автоотправка при копировании';

  @override
  String setAutoSendHint(String copy) {
    return 'Всё, что вы копируете ($copy), уходит в общий буфер';
  }

  @override
  String get setAutoReceive => 'Автоприём в системный буфер';

  @override
  String setAutoReceiveHint(String paste) {
    return 'Новые клипы сразу доступны по $paste';
  }

  @override
  String get setPrefer => 'Если в буфере и текст, и картинка';

  @override
  String get setPreferImage => 'Картинка';

  @override
  String get setPreferText => 'Текст';

  @override
  String get setSkipPasswordManagers => 'Не отправлять из менеджеров паролей';

  @override
  String get setPause => 'Пауза синхронизации';

  @override
  String get setPause5 => '5 м';

  @override
  String get setPause15 => '15 м';

  @override
  String get setPause60 => '1 ч';

  @override
  String get setResume => 'Возобновить';

  @override
  String get setHotkeys => 'Горячие клавиши';

  @override
  String get hkPush => 'Вставить в общий';

  @override
  String get hkPull => 'Скопировать из общего';

  @override
  String get hkShow => 'Показать окно';

  @override
  String get hkRecording => 'Нажмите сочетание…';

  @override
  String get setSystem => 'Система';

  @override
  String get setLaunchAtLogin => 'Запускать при входе';

  @override
  String get setNotifications => 'Уведомления о новых клипах';

  @override
  String get setNotificationsAndroid => 'Уведомление с кнопкой «Скопировать»';

  @override
  String get setSound => 'Звук';

  @override
  String get setMinimizeToTray => 'Сворачивать в трей при закрытии';

  @override
  String get setAppearance => 'Внешний вид';

  @override
  String get setTheme => 'Тема';

  @override
  String get themeSystem => 'Системная';

  @override
  String get themeLight => 'Светлая';

  @override
  String get themeDark => 'Тёмная';

  @override
  String get setLanguage => 'Язык';

  @override
  String get langRu => 'Русский';

  @override
  String get langEn => 'English';

  @override
  String get setStorage => 'Хранилище';

  @override
  String get setCache => 'Кэш истории';

  @override
  String setCacheHint(String size) {
    return '$size · только на этом устройстве';
  }

  @override
  String get clear => 'Очистить';

  @override
  String aboutVersion(String version) {
    return 'OxwaldBuffer $version';
  }

  @override
  String aboutProtocol(int v) {
    return 'Протокол v$v · лицензии';
  }

  @override
  String get setGeneral => 'Общие';

  @override
  String get sessionTitle => 'Требуется повторный вход';

  @override
  String sessionTitleNs(String ns) {
    return 'Требуется повторный вход в «$ns»';
  }

  @override
  String sessionPasswordChanged(String ns) {
    return 'Пароль неймспейса «$ns» был изменён администратором.';
  }

  @override
  String sessionReused(String ns) {
    return 'Сессия «$ns» завершена из соображений безопасности: токен был использован повторно.';
  }

  @override
  String sessionEnded(String ns) {
    return 'Сессия «$ns» завершена. Войдите снова.';
  }

  @override
  String get sessionRevoked =>
      'Это устройство было отозвано. Войдите заново, чтобы зарегистрировать его снова.';

  @override
  String get trayPush => 'Вставить в общий';

  @override
  String get trayPull => 'Скопировать из общего';

  @override
  String get trayNamespace => 'Неймспейс';

  @override
  String get trayAutoSend => 'Автоотправка';

  @override
  String get trayAutoReceive => 'Автоприём';

  @override
  String get trayPause15 => 'Пауза на 15 минут';

  @override
  String get trayOpen => 'Открыть OxwaldBuffer';

  @override
  String get trayQuit => 'Выйти из OxwaldBuffer';

  @override
  String get trayEmpty => 'Общий буфер пуст';

  @override
  String get notifImage => 'Изображение';

  @override
  String desktopNotifInClipboard(String preview, String paste) {
    return '$preview — уже в буфере, нажмите $paste';
  }

  @override
  String get timeNow => 'только что';

  @override
  String timeMinutes(int n) {
    return '$n мин назад';
  }

  @override
  String timeHours(int n) {
    return '$n ч назад';
  }

  @override
  String timeDays(int n) {
    return '$n дн назад';
  }

  @override
  String bytesB(String n) {
    return '$n Б';
  }

  @override
  String bytesKB(String n) {
    return '$n КБ';
  }

  @override
  String bytesMB(String n) {
    return '$n МБ';
  }

  @override
  String get toastMadeCurrent => 'Клип снова в общем буфере';

  @override
  String get toastDeleted => 'Клип удалён у всех';

  @override
  String get toastRevoked => 'Доступ отозван';

  @override
  String get toastRenamed => 'Переименовано';

  @override
  String get toastRotated => 'Ключ шифрования заменён';

  @override
  String get toastKeyRequested => 'Ключ запрошен у других устройств';

  @override
  String get toastLoggedOut => 'Вы вышли из неймспейса';

  @override
  String get toastRemoved => 'Неймспейс удалён с устройства';

  @override
  String get toastUpdated => 'Сохранено';

  @override
  String get errorMissingKey => 'Нет ключа шифрования для этого клипа';

  @override
  String get showPassword => 'Показать пароль';

  @override
  String get hidePassword => 'Скрыть пароль';

  @override
  String get more => 'Ещё';

  @override
  String get s09NotFound => 'Клип больше недоступен';

  @override
  String get s09Zoom => 'Масштаб';

  @override
  String toastDuplicate(String ns) {
    return 'Уже в «$ns»';
  }

  @override
  String get tabFiles => 'Файлы';

  @override
  String navFilesNew(int n) {
    String _temp0 = intl.Intl.pluralLogic(
      n,
      locale: localeName,
      other: '$n новых',
      one: '$n новый',
    );
    return '$_temp0';
  }

  @override
  String bytesGB(String n) {
    return '$n ГБ';
  }

  @override
  String filesCount(int n) {
    String _temp0 = intl.Intl.pluralLogic(
      n,
      locale: localeName,
      other: '$n файла',
      many: '$n файлов',
      few: '$n файла',
      one: '$n файл',
    );
    return '$_temp0';
  }

  @override
  String daysCount(int n) {
    String _temp0 = intl.Intl.pluralLogic(
      n,
      locale: localeName,
      other: '$n дня',
      many: '$n дней',
      few: '$n дня',
      one: '$n день',
    );
    return '$_temp0';
  }

  @override
  String get filesTitle => 'Файлы';

  @override
  String filesTitleNs(String ns) {
    return 'Файлы · $ns';
  }

  @override
  String filesKeptSub(String ns, String days) {
    return '$ns · хранятся $days';
  }

  @override
  String get filesSend => 'Отправить файл';

  @override
  String get filesDropHint => 'или перетащите файлы в окно';

  @override
  String get filesStorage => 'Хранилище';

  @override
  String filesStorageNs(String ns) {
    return 'Хранилище «$ns»';
  }

  @override
  String filesQuotaOf(String total) {
    return 'из $total';
  }

  @override
  String filesQuotaCaption(String days, String max) {
    return 'Файлы хранятся $days · до $max на файл · имена и содержимое зашифрованы';
  }

  @override
  String get filesQuotaLow => 'Почти нет места.';

  @override
  String get filesQuotaLowBody =>
      'Удалите старые файлы или дождитесь, пока они истекут.';

  @override
  String get filesEmpty => 'Файлов пока нет';

  @override
  String filesEmptyHint(String ns, String days) {
    return 'Отправьте файл кнопкой ниже или через «Поделиться → OxwaldBuffer» в любом приложении. Файлы видны всем устройствам «$ns» $days.';
  }

  @override
  String filesEmptyHintDesktop(String ns, String days) {
    return 'Отправьте файл кнопкой выше или перетащите его в окно. Файлы видны всем устройствам «$ns» $days.';
  }

  @override
  String filesExpiresDays(int n) {
    return 'удалится через $n дн.';
  }

  @override
  String filesExpiresHours(int n) {
    return 'удалится через $n ч';
  }

  @override
  String filesInDays(int n) {
    return 'через $n дн.';
  }

  @override
  String filesInHours(int n) {
    return 'через $n ч';
  }

  @override
  String get filesExpired => 'Срок хранения истёк';

  @override
  String filesUploading(String pct, String done, String total) {
    return 'Отправка $pct % · $done из $total';
  }

  @override
  String filesDownloading(String pct, String done, String total) {
    return 'Скачивание $pct % · $done из $total';
  }

  @override
  String filesDownloadingLocal(String pct, String done, String total) {
    return 'Скачивание по локальной сети $pct % · $done из $total';
  }

  @override
  String filesPercent(String pct) {
    return '$pct %';
  }

  @override
  String get filesQueued => 'В очереди';

  @override
  String filesPaused(String done, String total) {
    return 'Прервано на $done из $total · продолжится при подключении';
  }

  @override
  String get filesPausedShort => 'Прервано · ждём сеть';

  @override
  String get filesFailed => 'Не удалось отправить';

  @override
  String get filesDownloadFailed => 'Не удалось скачать';

  @override
  String get filesNoKey => 'Нет ключа для этого файла';

  @override
  String get filesNoKeyName => 'Зашифрованный файл';

  @override
  String filesNoKeyMeta(String epoch, String size) {
    return 'Нет ключа для этого файла · эпоха $epoch · $size';
  }

  @override
  String filesNoKeyBody(String epoch) {
    return 'Он зашифрован ключом эпохи $epoch, которого нет на этом устройстве (оно добавлено позже ротации). Ключ запрошен у других устройств.';
  }

  @override
  String get filesCorrupted => 'Файл повреждён';

  @override
  String get filesCorruptedBody =>
      'Метаданные не расшифровываются. Скачивание недоступно, файл можно удалить.';

  @override
  String get filesThisPhone => 'Этот телефон';

  @override
  String get filesActionDownload => 'Скачать';

  @override
  String get filesActionDownloadTo => 'Скачать в…';

  @override
  String get filesActionOpen => 'Открыть';

  @override
  String get filesActionReveal => 'Показать в папке';

  @override
  String get filesActionResume => 'Продолжить';

  @override
  String get filesActionRetry => 'Повторить';

  @override
  String get filesActionDelete => 'Удалить у всех';

  @override
  String get filesActionDetails => 'Подробности';

  @override
  String get filesActionShare => 'Поделиться…';

  @override
  String get filesActionCancel => 'Отменить';

  @override
  String get filesActionRemove => 'Убрать из списка';

  @override
  String filesDeleteTitle(String name) {
    return 'Удалить «$name» у всех?';
  }

  @override
  String filesDeleteBody(String ns) {
    return 'Файл будет удалён с сервера для всех устройств «$ns». Уже скачанные копии останутся на устройствах.';
  }

  @override
  String filesDetailsFrom(String ns, String device) {
    return '$ns · от $device';
  }

  @override
  String get filesMetaSize => 'Размер';

  @override
  String get filesMetaSender => 'Отправитель';

  @override
  String get filesMetaUploaded => 'Загружен';

  @override
  String get filesMetaExpires => 'Удалится';

  @override
  String get filesMetaEncryption => 'Шифрование';

  @override
  String get filesMetaSavesTo => 'Сохранится в';

  @override
  String get filesMetaSavedTo => 'Скачан в';

  @override
  String filesEncryptionValue(String epoch) {
    return 'AES-256-GCM · эпоха $epoch · имя тоже зашифровано';
  }

  @override
  String get filesAskEachTime => 'Выбор при скачивании';

  @override
  String filesSavedNote(String path) {
    return 'Скачан в $path';
  }

  @override
  String filesDropOk(String ns) {
    return 'Отпустите, чтобы отправить в «$ns»';
  }

  @override
  String filesDropPartial(String n, String total) {
    return 'Отпустите, чтобы отправить $n из $total';
  }

  @override
  String get filesDropNo => 'Этот файл нельзя отправить';

  @override
  String filesDropSummary(String files, String size, String free) {
    return '$files · $size · свободно $free';
  }

  @override
  String get filesDropFolder => 'Папки не поддерживаются — упакуйте в архив';

  @override
  String get filesDropNote =>
      'Активный неймспейс · E2E, имена файлов тоже зашифрованы';

  @override
  String get filesDropTooLargeNote => 'Сожмите или разделите файл';

  @override
  String filesDropLogin(String ns) {
    return 'Сначала войдите в «$ns»';
  }

  @override
  String get filesDropWaitingKey => 'Ждём ключ шифрования';

  @override
  String filesDropMore(String n) {
    return '+ ещё $n';
  }

  @override
  String errorQuota(String ns, String free, String total) {
    return 'Недостаточно места в «$ns»: свободно $free из $total';
  }

  @override
  String get filesShareTitle => 'Отправить в OxwaldBuffer';

  @override
  String get filesShareNamespace => 'Неймспейс';

  @override
  String get filesShareLogin => 'Требуется вход — откройте OxwaldBuffer';

  @override
  String filesShareFilesCaption(String files, String size) {
    return '$files · $size';
  }

  @override
  String get filesShareSend => 'Отправить';

  @override
  String filesShareSendSome(String n, String total) {
    return 'Отправить $n из $total';
  }

  @override
  String filesShareTooLarge(String size, String max) {
    return '$size · больше $max, не будет отправлен';
  }

  @override
  String filesShareQuota(String ns) {
    return 'Недостаточно места в «$ns».';
  }

  @override
  String filesShareQuotaBody(String free, String total, String need) {
    return 'Свободно $free из $total, нужно $need.';
  }

  @override
  String filesShareOpenFiles(String ns) {
    return 'Открыть файлы «$ns»';
  }

  @override
  String get filesShareNoNs => 'Сначала добавьте неймспейс';

  @override
  String get filesShareOpenApp => 'Открыть OxwaldBuffer';

  @override
  String get filesShareAsClip => 'Отправить как клип';

  @override
  String get filesShareText =>
      'Текст из другого приложения можно отправить в общий буфер.';

  @override
  String get settingsFiles => 'Файлы';

  @override
  String get settingsFilesFolder => 'Папка для загрузок';

  @override
  String get settingsFilesChange => 'Изменить';

  @override
  String get settingsFilesAsk => 'Всегда спрашивать, куда сохранять';

  @override
  String get settingsFilesAskHint => '«Скачать» ведёт себя как «Скачать в…»';

  @override
  String get settingsFilesNotify => 'Уведомлять о новых файлах';

  @override
  String get settingsFilesNotifyHint =>
      'Тост в окне, системное уведомление — когда окно скрыто';

  @override
  String toastFileShared(String device, String name) {
    return '$device поделился файлом $name';
  }

  @override
  String toastFilesShared(int n, String device) {
    String _temp0 = intl.Intl.pluralLogic(
      n,
      locale: localeName,
      other: '$device поделился $n файлами',
      one: '$device поделился $n файлом',
    );
    return '$_temp0';
  }

  @override
  String toastFileSent(String ns) {
    return 'Файл отправлен в «$ns»';
  }

  @override
  String toastFilesSending(int n, String ns) {
    String _temp0 = intl.Intl.pluralLogic(
      n,
      locale: localeName,
      other: 'Отправка $n файлов в «$ns»',
      one: 'Отправка $n файла в «$ns»',
    );
    return '$_temp0';
  }

  @override
  String toastFileDownloaded(String name) {
    return 'Скачано: $name';
  }

  @override
  String get toastDownloadPaused =>
      'Загрузка прервана — продолжится при подключении';

  @override
  String get toastFileDeleted => 'Файл удалён у всех';

  @override
  String get filesErrorGone => 'Файл удалён или срок хранения истёк';

  @override
  String get filesErrorCorrupted => 'Файл повреждён и не сохранён';

  @override
  String get filesErrorIo => 'Не удалось прочитать или записать файл';

  @override
  String get errorStorageFull => 'На сервере закончилось место';

  @override
  String get filesErrorUnsupported => 'Сервер не поддерживает файлы';

  @override
  String get filesErrorInterrupted => 'Соединение прервано. Повторите позже';

  @override
  String get filesErrorOpen => 'Не удалось открыть файл';

  @override
  String notifFileShared(String device, String name, String size) {
    return '$device поделился файлом $name · $size';
  }

  @override
  String notifFilesShared(int n, String device) {
    String _temp0 = intl.Intl.pluralLogic(
      n,
      locale: localeName,
      other: '$device поделился $n файлами',
      one: '$device поделился $n файлом',
    );
    return '$_temp0';
  }

  @override
  String filesEpoch(String epoch) {
    return 'эпоха $epoch';
  }

  @override
  String filesDropFree(String free) {
    return 'Свободно $free';
  }

  @override
  String get localConcealed => 'Скрыто (менеджер паролей)';

  @override
  String get filesRiskyTitle => 'Открыть этот файл?';

  @override
  String filesRiskyBody(String name) {
    return '$name может запускать программы или менять настройки этого устройства. Открывайте, только если доверяете отправителю и ждали этот файл.';
  }

  @override
  String get filesRiskyOpen => 'Всё равно открыть';

  @override
  String get errorWeakParams => 'Сервер требует небезопасные параметры пароля';

  @override
  String get errorWeakParamsHint =>
      'Сервер запросил параметры Argon2 ниже безопасного минимума, поэтому пароль не использовался. Сервер может быть неправильно настроен или вредоносен — обратитесь к администратору.';

  @override
  String get paramsChangedTitle => 'Параметры пароля изменились';

  @override
  String get paramsChangedBody =>
      'Параметры пароля на сервере изменились. Это ожидаемо, только если администратор сменил пароль неймспейса. Продолжить?';

  @override
  String get paramsChangedContinue => 'Продолжить';

  @override
  String get textActionOpenLink => 'Открыть ссылку';

  @override
  String textActionOpenHost(String host) {
    return 'Открыть $host';
  }

  @override
  String get textActionCall => 'Позвонить';

  @override
  String textActionCallNumber(String number) {
    return 'Позвонить $number';
  }

  @override
  String get textActionCopyNumber => 'Скопировать номер';

  @override
  String textActionCopyCode(String code) {
    return 'Скопировать код $code';
  }

  @override
  String get toastCodeCopied => 'Код скопирован';

  @override
  String get toastNumberCopied => 'Номер скопирован';

  @override
  String get toastOpenFailed => 'Не удалось открыть';

  @override
  String get richRendered => 'Оформление';

  @override
  String get richSource => 'Исходник';

  @override
  String get clipKindHtml => 'HTML';

  @override
  String get clipKindMarkdown => 'Markdown';

  @override
  String get richImageBlocked => 'Изображение не загружается';

  @override
  String get setSecurity => 'Безопасность';

  @override
  String get setBiometricLock => 'Блокировка биометрией';

  @override
  String get setBiometricLockHint =>
      'Отпечаток, лицо или пароль устройства для просмотра истории';

  @override
  String get setBiometricUnavailable =>
      'Недоступно: на этом устройстве не настроены биометрия или пароль';

  @override
  String get setLockAfter => 'Блокировать после ухода из приложения';

  @override
  String get lockImmediately => 'Сразу';

  @override
  String get lock1m => '1 мин';

  @override
  String get lock5m => '5 мин';

  @override
  String get lock15m => '15 мин';

  @override
  String get lockTitle => 'Приложение заблокировано';

  @override
  String get lockBody =>
      'История и содержимое клипов скрыты. Синхронизация и меню в трее продолжают работать.';

  @override
  String get lockUnlock => 'Разблокировать';

  @override
  String get lockReason => 'Разблокируйте, чтобы увидеть буфер';

  @override
  String get lockEnableReason => 'Подтвердите, чтобы включить блокировку';

  @override
  String get lockFailed => 'Не удалось подтвердить личность';

  @override
  String get trayLocked => 'Заблокировано';

  @override
  String durSeconds(int n) {
    return '$n с';
  }

  @override
  String durMinutes(int n) {
    return '$n мин';
  }

  @override
  String toastPushedSecret(String ns, String time) {
    return 'Секрет отправлен в «$ns» · исчезнет через $time';
  }

  @override
  String get toastPushedPlain =>
      'Отправлено без форматирования: слишком большой или сервер не поддерживает';

  @override
  String get toastPushedNotSecret =>
      'Отправлено как обычный клип: сервер не поддерживает секреты';

  @override
  String toastPulledSecret(String time) {
    return 'Скопировано · буфер очистится через $time';
  }

  @override
  String get toastPinned => 'Закреплено для всех';

  @override
  String get toastUnpinned => 'Откреплено';

  @override
  String errorTooManyPinned(int max) {
    return 'Можно закрепить не больше $max клипов — сначала открепите лишние';
  }

  @override
  String get errorPinningUnsupported => 'Сервер не поддерживает закрепление';

  @override
  String get pinAction => 'Закрепить';

  @override
  String get unpinAction => 'Открепить';

  @override
  String get historyPinned => 'Закреплённые';

  @override
  String get pinnedHint => 'Закреплён: не удаляется при переполнении истории';

  @override
  String get actionPushSecret => 'Отправить как секрет';

  @override
  String actionPushSecretHint(String time) {
    return 'Исчезнет со всех устройств через $time';
  }

  @override
  String get actionPushMore => 'Долгое нажатие — другие варианты отправки';

  @override
  String get secretBadge => 'Секрет';

  @override
  String secretExpiresIn(String time) {
    return 'исчезнет через $time';
  }

  @override
  String get secretReveal => 'Нажмите, чтобы показать';

  @override
  String get secretHide => 'Скрыть';

  @override
  String get clipSecretPreview => 'Секретный клип';

  @override
  String get secretHint =>
      'Самоуничтожающийся клип: не сохраняется на диск, скрыт от менеджеров буфера, буфер обмена очищается автоматически';

  @override
  String get sigVerified => 'Подписано';

  @override
  String get sigUnverified => 'Без подписи';

  @override
  String get sigInvalid => 'Подпись неверна';

  @override
  String get sigVerifiedHint =>
      'Подпись отправителя проверена: содержимое не менялось по дороге';

  @override
  String get sigUnverifiedHint =>
      'Подпись не проверить: отправитель на версии до 1.4 или его ключ подписи сейчас не проверить';

  @override
  String get sigInvalidHint =>
      'Подпись не сходится: содержимое могло быть подменено. Автоматически не копируется';

  @override
  String get bannerSigInvalid => 'Подпись недействительна.';

  @override
  String get bannerSigInvalidHint =>
      'Клип мог быть подменён сервером или злоумышленником. Автоматически он не копируется — проверьте содержимое перед использованием.';

  @override
  String get bannerFileSigInvalidHint =>
      'Файл мог быть подменён. Не открывайте его, если не уверены в отправителе.';

  @override
  String get devSigningVerified => 'Подпись: ключ подтверждён';

  @override
  String get devSigningNone => 'Подпись: нет (версия до 1.4)';

  @override
  String get devSigningInvalid => 'Ключ подписи не подтверждён паролем';

  @override
  String get devSigningUnverifiable => 'Подпись: сейчас не проверить';

  @override
  String get bannerSigningInvalid => 'Ключ подписи не подтверждён.';

  @override
  String get bannerSigningInvalidHint =>
      'Клипы и файлы такого устройства помечаются как недействительные. Если вы его не узнаёте — отзовите доступ.';

  @override
  String get nsInfoTitle => 'Шифрование и возможности';

  @override
  String get nsInfoHint =>
      'Задаются администратором сервера и обновляются сразу';

  @override
  String get nsInfoHideMetadata => 'Скрытие метаданных';

  @override
  String get nsInfoHideMetadataHint =>
      'Сервер не видит тип и точный размер клипов';

  @override
  String get nsInfoRotation => 'Автосмена ключа';

  @override
  String nsInfoRotationEvery(int n) {
    return 'каждые $n дн.';
  }

  @override
  String get nsInfoEpoch => 'Текущая эпоха ключа';

  @override
  String nsInfoEpochValue(int epoch, String age) {
    return '$epoch · создана $age';
  }

  @override
  String get nsInfoPinned => 'Закреплённые клипы';

  @override
  String nsInfoPinnedValue(int n) {
    return 'до $n';
  }

  @override
  String get nsInfoResume => 'Докачка файлов';

  @override
  String get nsInfoSigning => 'Подпись содержимого';

  @override
  String get nsInfoRich => 'Форматированный текст и секреты';

  @override
  String get nsInfoOn => 'Вкл';

  @override
  String get nsInfoOff => 'Выкл';

  @override
  String get nsInfoSupported => 'Поддерживается';

  @override
  String get nsInfoUnsupported => 'Не поддерживается';

  @override
  String get nsInfoOldServer =>
      'Сервер версии до 1.2: закрепление, секретные клипы, подписи и докачка недоступны';

  @override
  String get setClipboard => 'Буфер обмена';

  @override
  String get setSendRichText => 'Отправлять форматированный текст (HTML)';

  @override
  String get setSendRichTextHint =>
      'Обычный текст — если HTML велик или сервер старый';

  @override
  String get setSendConcealedAsSecret => 'Отправлять как самоуничтожающийся';

  @override
  String get setSendConcealedAsSecretHint =>
      'Содержимое менеджеров паролей уходит секретным клипом';

  @override
  String get setSecretLifetime => 'Время жизни секретного клипа';

  @override
  String get setClearClipboardAfter => 'Очищать буфер после секрета через';

  @override
  String filesPausedResume(String done, String total) {
    return 'Приостановлено на $done из $total · продолжится автоматически';
  }

  @override
  String get filesPausedResumeShort => 'Приостановлено · продолжится';

  @override
  String get filesMetaSignature => 'Подпись';

  @override
  String get sigRevoked => 'Отозванное устройство';

  @override
  String get sigRevokedHint =>
      'Подпись верна, но устройство отправителя отозвано: его ключи могут быть у чужих. Автоматически не копируется';

  @override
  String get bannerSigRevoked => 'Отправлено отозванным устройством.';

  @override
  String get bannerSigRevokedHint =>
      'Подпись верна, но это устройство было отозвано — его ключи могли попасть к посторонним. Автоматически клип не копируется, проверьте содержимое.';

  @override
  String get sigMissing => 'Нет подписи';

  @override
  String get sigMissingHint =>
      'Устройство отправителя подписывает содержимое, но это пришло без подписи: его могли подменить. Автоматически не копируется';

  @override
  String get bannerSigMissing => 'Подпись отсутствует.';

  @override
  String get bannerSigMissingHint =>
      'У устройства отправителя есть ключ подписи, но клип пришёл без подписи — его мог подменить сервер или злоумышленник. Автоматически он не копируется, проверьте содержимое.';

  @override
  String get bannerFileSigMissingHint =>
      'У устройства отправителя есть ключ подписи, но файл пришёл без подписи — его мог подменить сервер или злоумышленник. Не открывайте его, если не уверены в отправителе.';

  @override
  String get bannerDowngrade =>
      'Сервер перестал сообщать о поддержке подписей.';

  @override
  String get bannerDowngradeHint =>
      'Раньше он поддерживал подписи (1.2). Клипы от устройств с ключом подписи, пришедшие без подписи, помечаются и автоматически не копируются. Уточните у администратора сервера.';

  @override
  String get bannerFileSigRevokedHint =>
      'Файл подписан отозванным устройством. Не открывайте его, если не уверены в отправителе.';

  @override
  String get toastUntrustedNotCopied =>
      'Не скопировано: подпись последнего клипа вызывает сомнения. Откройте его, чтобы проверить';

  @override
  String get toastQueuedSecretDropped =>
      'Секрет не отправлен: сервер больше не поддерживает секретные клипы';

  @override
  String get notifLockedBody => 'Новый клип';

  @override
  String get quickActionLocked =>
      'Разблокируйте OxwaldBuffer, чтобы скопировать клип';

  @override
  String get accountTab => 'Аккаунт';

  @override
  String get accountSignIn => 'Вход в OxwaldPass';

  @override
  String get accountUsePass => 'Открыть OxwaldPass';

  @override
  String get accountUsePassword => 'Войти с паролем';

  @override
  String get accountUsePasskey => 'Войти с ключом доступа';

  @override
  String get accountUseQr => 'Войти по QR-коду';

  @override
  String get accountQrHelp =>
      'Отсканируйте код на другом устройстве и подтвердите вход.';

  @override
  String get accountIdentifier => 'Логин или почта';

  @override
  String get accountPassword => 'Пароль';

  @override
  String get accountTotp => 'Код двухфакторной защиты';

  @override
  String get accountSignOut => 'Выйти из аккаунта';

  @override
  String get accountNotifyClips => 'Уведомлять о новых клипах';

  @override
  String get accountVault => 'Синхронизация настроек через OxwaldVault';

  @override
  String get accountVaultKey => 'Ключ восстановления';

  @override
  String get accountVaultHelp =>
      'Сохраните этот ключ. Введите его на других устройствах, чтобы синхронизировать настройки уведомлений.';

  @override
  String get accountVaultFailed =>
      'OxwaldVault не смог открыть настройки с этим ключом.';

  @override
  String get accountFileHandedOff =>
      'Выбранный файл открыт в приложении для передачи';

  @override
  String get accountGroups => 'Пространства';

  @override
  String get accountHideSpace => 'Убрать с этого устройства';

  @override
  String get accountShowSpace => 'Вернуть на это устройство';

  @override
  String get accountHiddenSpace => 'Убрано с этого устройства';

  @override
  String get accountCreateFamily => 'Создать семью';

  @override
  String get accountCreateTeam => 'Создать команду';

  @override
  String get accountPersonal => 'Личное';

  @override
  String get accountUnavailable =>
      'Не удалось подключиться к OxwaldPass. Попробуйте ещё раз.';

  @override
  String get accountDeviceRevoked =>
      'Доступ с устройства отозван. Войдите снова, чтобы зарегистрировать устройство.';

  @override
  String get accountPassUnavailable =>
      'Откройте установленное приложение OxwaldPass и попробуйте ещё раз.';

  @override
  String get accountPasskeyUnavailable =>
      'Ключ доступа недоступен на этом устройстве.';

  @override
  String get accountInvalidCredentials =>
      'Проверьте данные для входа и код двухфакторной защиты.';

  @override
  String get accountDenied => 'Вход отклонён.';

  @override
  String get accountExpired => 'Срок действия кода истёк. Запросите новый код.';
}
