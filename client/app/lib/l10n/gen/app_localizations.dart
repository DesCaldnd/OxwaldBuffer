import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:intl/intl.dart' as intl;

import 'app_localizations_en.dart';
import 'app_localizations_ru.dart';

// ignore_for_file: type=lint

/// Callers can lookup localized strings with an instance of AppLocalizations
/// returned by `AppLocalizations.of(context)`.
///
/// Applications need to include `AppLocalizations.delegate()` in their app's
/// `localizationDelegates` list, and the locales they support in the app's
/// `supportedLocales` list. For example:
///
/// ```dart
/// import 'gen/app_localizations.dart';
///
/// return MaterialApp(
///   localizationsDelegates: AppLocalizations.localizationsDelegates,
///   supportedLocales: AppLocalizations.supportedLocales,
///   home: MyApplicationHome(),
/// );
/// ```
///
/// ## Update pubspec.yaml
///
/// Please make sure to update your pubspec.yaml to include the following
/// packages:
///
/// ```yaml
/// dependencies:
///   # Internationalization support.
///   flutter_localizations:
///     sdk: flutter
///   intl: any # Use the pinned version from flutter_localizations
///
///   # Rest of dependencies
/// ```
///
/// ## iOS Applications
///
/// iOS applications define key application metadata, including supported
/// locales, in an Info.plist file that is built into the application bundle.
/// To configure the locales supported by your app, you’ll need to edit this
/// file.
///
/// First, open your project’s ios/Runner.xcworkspace Xcode workspace file.
/// Then, in the Project Navigator, open the Info.plist file under the Runner
/// project’s Runner folder.
///
/// Next, select the Information Property List item, select Add Item from the
/// Editor menu, then select Localizations from the pop-up menu.
///
/// Select and expand the newly-created Localizations item then, for each
/// locale your application supports, add a new item and select the locale
/// you wish to add from the pop-up menu in the Value field. This list should
/// be consistent with the languages listed in the AppLocalizations.supportedLocales
/// property.
abstract class AppLocalizations {
  AppLocalizations(String locale)
    : localeName = intl.Intl.canonicalizedLocale(locale.toString());

  final String localeName;

  static AppLocalizations of(BuildContext context) {
    return Localizations.of<AppLocalizations>(context, AppLocalizations)!;
  }

  static const LocalizationsDelegate<AppLocalizations> delegate =
      _AppLocalizationsDelegate();

  /// A list of this localizations delegate along with the default localizations
  /// delegates.
  ///
  /// Returns a list of localizations delegates containing this delegate along with
  /// GlobalMaterialLocalizations.delegate, GlobalCupertinoLocalizations.delegate,
  /// and GlobalWidgetsLocalizations.delegate.
  ///
  /// Additional delegates can be added by appending to this list in
  /// MaterialApp. This list does not have to be used at all if a custom list
  /// of delegates is preferred or required.
  static const List<LocalizationsDelegate<dynamic>> localizationsDelegates =
      <LocalizationsDelegate<dynamic>>[
        delegate,
        GlobalMaterialLocalizations.delegate,
        GlobalCupertinoLocalizations.delegate,
        GlobalWidgetsLocalizations.delegate,
      ];

  /// A list of this localizations delegate's supported locales.
  static const List<Locale> supportedLocales = <Locale>[
    Locale('en'),
    Locale('ru'),
  ];

  /// No description provided for @appTitle.
  ///
  /// In ru, this message translates to:
  /// **'OxwaldBuffer'**
  String get appTitle;

  /// No description provided for @s10VerifyBody.
  ///
  /// In ru, this message translates to:
  /// **'Сравните отпечаток с тем, что показывает «{device}» в разделе «Устройства». Если он не совпадает — отзовите доступ.'**
  String s10VerifyBody(String device);

  /// No description provided for @s10VerifyTheirs.
  ///
  /// In ru, this message translates to:
  /// **'Отпечаток «{device}»'**
  String s10VerifyTheirs(String device);

  /// No description provided for @s10VerifyMine.
  ///
  /// In ru, this message translates to:
  /// **'Отпечаток этого устройства'**
  String get s10VerifyMine;

  /// No description provided for @s10EpochShort.
  ///
  /// In ru, this message translates to:
  /// **'Эпоха {epoch} · {date}'**
  String s10EpochShort(int epoch, String date);

  /// No description provided for @s11LabelTitle.
  ///
  /// In ru, this message translates to:
  /// **'Название неймспейса'**
  String get s11LabelTitle;

  /// No description provided for @s11NotFound.
  ///
  /// In ru, this message translates to:
  /// **'Неймспейс не найден'**
  String get s11NotFound;

  /// No description provided for @s12HotkeyChange.
  ///
  /// In ru, this message translates to:
  /// **'Изменить сочетание'**
  String get s12HotkeyChange;

  /// No description provided for @s12HotkeyCancel.
  ///
  /// In ru, this message translates to:
  /// **'Esc — отмена'**
  String get s12HotkeyCancel;

  /// No description provided for @s10DevicesCount.
  ///
  /// In ru, this message translates to:
  /// **'{total, plural, one{{total} устройство} few{{total} устройства} many{{total} устройств} other{{total} устройства}} · {online} в сети'**
  String s10DevicesCount(int total, int online);

  /// No description provided for @actionPush.
  ///
  /// In ru, this message translates to:
  /// **'Вставить'**
  String get actionPush;

  /// No description provided for @actionPushHint.
  ///
  /// In ru, this message translates to:
  /// **'Отправить мой буфер'**
  String get actionPushHint;

  /// No description provided for @actionPushHintShort.
  ///
  /// In ru, this message translates to:
  /// **'Отправить мой'**
  String get actionPushHintShort;

  /// No description provided for @actionPull.
  ///
  /// In ru, this message translates to:
  /// **'Скопировать'**
  String get actionPull;

  /// No description provided for @actionPullHint.
  ///
  /// In ru, this message translates to:
  /// **'Забрать общий'**
  String get actionPullHint;

  /// No description provided for @actionPushing.
  ///
  /// In ru, this message translates to:
  /// **'Отправка…'**
  String get actionPushing;

  /// No description provided for @actionPulling.
  ///
  /// In ru, this message translates to:
  /// **'Получение…'**
  String get actionPulling;

  /// No description provided for @clipShared.
  ///
  /// In ru, this message translates to:
  /// **'Общий буфер'**
  String get clipShared;

  /// No description provided for @clipLocal.
  ///
  /// In ru, this message translates to:
  /// **'Мой буфер сейчас'**
  String get clipLocal;

  /// No description provided for @clipEmptyTitle.
  ///
  /// In ru, this message translates to:
  /// **'Общий буфер пуст'**
  String get clipEmptyTitle;

  /// No description provided for @clipEmpty.
  ///
  /// In ru, this message translates to:
  /// **'Скопируйте что-нибудь на этом устройстве и нажмите «Вставить».'**
  String get clipEmpty;

  /// No description provided for @clipKindText.
  ///
  /// In ru, this message translates to:
  /// **'Текст'**
  String get clipKindText;

  /// No description provided for @clipKindImage.
  ///
  /// In ru, this message translates to:
  /// **'Изображение'**
  String get clipKindImage;

  /// No description provided for @clipDecryptError.
  ///
  /// In ru, this message translates to:
  /// **'Не удалось расшифровать'**
  String get clipDecryptError;

  /// No description provided for @errorDecrypt.
  ///
  /// In ru, this message translates to:
  /// **'Не удалось расшифровать. Возможно, ключ устарел — войдите снова.'**
  String get errorDecrypt;

  /// No description provided for @clipEpoch.
  ///
  /// In ru, this message translates to:
  /// **'E2E · эпоха {epoch}'**
  String clipEpoch(int epoch);

  /// No description provided for @clipChars.
  ///
  /// In ru, this message translates to:
  /// **'{count} симв.'**
  String clipChars(int count);

  /// No description provided for @fromCache.
  ///
  /// In ru, this message translates to:
  /// **'из кэша'**
  String get fromCache;

  /// No description provided for @statusOnline.
  ///
  /// In ru, this message translates to:
  /// **'Подключено · E2E'**
  String get statusOnline;

  /// No description provided for @statusReconnecting.
  ///
  /// In ru, this message translates to:
  /// **'Переподключение…'**
  String get statusReconnecting;

  /// No description provided for @statusConnecting.
  ///
  /// In ru, this message translates to:
  /// **'Подключение…'**
  String get statusConnecting;

  /// No description provided for @statusOffline.
  ///
  /// In ru, this message translates to:
  /// **'Нет сети'**
  String get statusOffline;

  /// No description provided for @statusWaitingKey.
  ///
  /// In ru, this message translates to:
  /// **'Ожидание ключа'**
  String get statusWaitingKey;

  /// No description provided for @statusPausedUntil.
  ///
  /// In ru, this message translates to:
  /// **'Пауза до {time}'**
  String statusPausedUntil(String time);

  /// No description provided for @statusNeedsLogin.
  ///
  /// In ru, this message translates to:
  /// **'Требуется вход'**
  String get statusNeedsLogin;

  /// No description provided for @statusCertChanged.
  ///
  /// In ru, this message translates to:
  /// **'Сертификат изменился'**
  String get statusCertChanged;

  /// No description provided for @toastPushed.
  ///
  /// In ru, this message translates to:
  /// **'Отправлено в «{ns}»'**
  String toastPushed(String ns);

  /// No description provided for @toastQueued.
  ///
  /// In ru, this message translates to:
  /// **'Нет связи — клип отправится позже'**
  String get toastQueued;

  /// No description provided for @toastPulled.
  ///
  /// In ru, this message translates to:
  /// **'Скопировано в буфер обмена'**
  String get toastPulled;

  /// No description provided for @toastReceived.
  ///
  /// In ru, this message translates to:
  /// **'Получено от {device}'**
  String toastReceived(String device);

  /// No description provided for @toastKeyServed.
  ///
  /// In ru, this message translates to:
  /// **'{device} присоединился, ключ передан'**
  String toastKeyServed(String device);

  /// No description provided for @toastPushFailed.
  ///
  /// In ru, this message translates to:
  /// **'Не удалось отправить'**
  String get toastPushFailed;

  /// No description provided for @toastRetry.
  ///
  /// In ru, this message translates to:
  /// **'Повторить'**
  String get toastRetry;

  /// No description provided for @toastLocalEmpty.
  ///
  /// In ru, this message translates to:
  /// **'Системный буфер пуст'**
  String get toastLocalEmpty;

  /// No description provided for @toastClipboardReadFailed.
  ///
  /// In ru, this message translates to:
  /// **'Не удалось прочитать системный буфер — попробуйте ещё раз'**
  String get toastClipboardReadFailed;

  /// No description provided for @toastPausedUntil.
  ///
  /// In ru, this message translates to:
  /// **'Синхронизация на паузе до {time}'**
  String toastPausedUntil(String time);

  /// No description provided for @toastResume.
  ///
  /// In ru, this message translates to:
  /// **'Возобновить'**
  String get toastResume;

  /// No description provided for @errorAuth.
  ///
  /// In ru, this message translates to:
  /// **'Неверный пароль или имя неймспейса'**
  String get errorAuth;

  /// No description provided for @errorRateLimit.
  ///
  /// In ru, this message translates to:
  /// **'Слишком много попыток. Повторите через {time}'**
  String errorRateLimit(String time);

  /// No description provided for @errorTooLarge.
  ///
  /// In ru, this message translates to:
  /// **'Слишком большой файл: {size} (максимум {max})'**
  String errorTooLarge(String size, String max);

  /// No description provided for @errorGeneric.
  ///
  /// In ru, this message translates to:
  /// **'Что-то пошло не так'**
  String get errorGeneric;

  /// No description provided for @errorServerUnavailable.
  ///
  /// In ru, this message translates to:
  /// **'Сервер недоступен.'**
  String get errorServerUnavailable;

  /// No description provided for @errorServerUnavailableHint.
  ///
  /// In ru, this message translates to:
  /// **'Проверьте адрес и порт, и что buffer-server запущен.'**
  String get errorServerUnavailableHint;

  /// No description provided for @errorProtocol.
  ///
  /// In ru, this message translates to:
  /// **'Неподдерживаемая версия протокола'**
  String get errorProtocol;

  /// No description provided for @errorCertChanged.
  ///
  /// In ru, this message translates to:
  /// **'Сертификат сервера изменился'**
  String get errorCertChanged;

  /// No description provided for @errorCertChangedHint.
  ///
  /// In ru, this message translates to:
  /// **'Подключение заблокировано: отпечаток сертификата не совпадает с закреплённым.'**
  String get errorCertChangedHint;

  /// No description provided for @errorDuplicate.
  ///
  /// In ru, this message translates to:
  /// **'Этот неймспейс уже добавлен'**
  String get errorDuplicate;

  /// No description provided for @errorTooManyDevices.
  ///
  /// In ru, this message translates to:
  /// **'Достигнут лимит устройств в неймспейсе'**
  String get errorTooManyDevices;

  /// No description provided for @errorInvalidAddress.
  ///
  /// In ru, this message translates to:
  /// **'Укажите адрес вида host:port'**
  String get errorInvalidAddress;

  /// No description provided for @errorInvalidNamespace.
  ///
  /// In ru, this message translates to:
  /// **'Имя: строчные латинские буквы, цифры, . _ -'**
  String get errorInvalidNamespace;

  /// No description provided for @errorPasswordEmpty.
  ///
  /// In ru, this message translates to:
  /// **'Введите пароль'**
  String get errorPasswordEmpty;

  /// No description provided for @bannerOffline.
  ///
  /// In ru, this message translates to:
  /// **'Нет соединения.'**
  String get bannerOffline;

  /// No description provided for @bannerOfflineHint.
  ///
  /// In ru, this message translates to:
  /// **'«Вставить» отправит клип, когда связь появится.'**
  String get bannerOfflineHint;

  /// No description provided for @bannerUnverified.
  ///
  /// In ru, this message translates to:
  /// **'Обнаружено неподтверждённое устройство.'**
  String get bannerUnverified;

  /// No description provided for @bannerUnverifiedHint.
  ///
  /// In ru, this message translates to:
  /// **'Его ключ не подписан паролем неймспейса — возможна подмена на сервере.'**
  String get bannerUnverifiedHint;

  /// No description provided for @bannerQueued.
  ///
  /// In ru, this message translates to:
  /// **'Клип в очереди на отправку'**
  String get bannerQueued;

  /// No description provided for @welcomeTitle.
  ///
  /// In ru, this message translates to:
  /// **'Общий буфер обмена'**
  String get welcomeTitle;

  /// No description provided for @welcomeBody.
  ///
  /// In ru, this message translates to:
  /// **'Копируйте на одном устройстве — вставляйте на другом. Для начала подключитесь к неймспейсу на вашем сервере.'**
  String get welcomeBody;

  /// No description provided for @welcomeBodyShort.
  ///
  /// In ru, this message translates to:
  /// **'Копируйте на одном устройстве — вставляйте на другом.'**
  String get welcomeBodyShort;

  /// No description provided for @welcomeE2e.
  ///
  /// In ru, this message translates to:
  /// **'Сквозное шифрование AES-256, сервер не видит данные'**
  String get welcomeE2e;

  /// No description provided for @welcomeE2eShort.
  ///
  /// In ru, this message translates to:
  /// **'Сквозное шифрование AES-256'**
  String get welcomeE2eShort;

  /// No description provided for @welcomeMedia.
  ///
  /// In ru, this message translates to:
  /// **'Текст и изображения до 20 МБ'**
  String get welcomeMedia;

  /// No description provided for @welcomeMediaShort.
  ///
  /// In ru, this message translates to:
  /// **'Текст и изображения'**
  String get welcomeMediaShort;

  /// No description provided for @welcomeHotkeys.
  ///
  /// In ru, this message translates to:
  /// **'Работает с обычными {copy} / {paste}'**
  String welcomeHotkeys(String copy, String paste);

  /// No description provided for @welcomePlatforms.
  ///
  /// In ru, this message translates to:
  /// **'Телефон, Mac, Windows, Linux'**
  String get welcomePlatforms;

  /// No description provided for @addNamespace.
  ///
  /// In ru, this message translates to:
  /// **'Добавить неймспейс'**
  String get addNamespace;

  /// Android tile / widget action without an active namespace (shown as a system toast).
  ///
  /// In ru, this message translates to:
  /// **'Сначала добавьте неймспейс в Buffer'**
  String get quickActionNoNamespace;

  /// No description provided for @addShort.
  ///
  /// In ru, this message translates to:
  /// **'Добавить'**
  String get addShort;

  /// No description provided for @howToServer.
  ///
  /// In ru, this message translates to:
  /// **'Как поднять свой сервер'**
  String get howToServer;

  /// No description provided for @newNamespace.
  ///
  /// In ru, this message translates to:
  /// **'Новый неймспейс'**
  String get newNamespace;

  /// No description provided for @stepServer.
  ///
  /// In ru, this message translates to:
  /// **'Сервер'**
  String get stepServer;

  /// No description provided for @stepPassword.
  ///
  /// In ru, this message translates to:
  /// **'Пароль'**
  String get stepPassword;

  /// No description provided for @fieldServer.
  ///
  /// In ru, this message translates to:
  /// **'Адрес сервера'**
  String get fieldServer;

  /// No description provided for @fieldServerHint.
  ///
  /// In ru, this message translates to:
  /// **'или вставьте ссылку buffer://… из лога сервера'**
  String get fieldServerHint;

  /// No description provided for @linkPinned.
  ///
  /// In ru, this message translates to:
  /// **'Отпечаток сертификата из ссылки закреплён'**
  String get linkPinned;

  /// No description provided for @fieldNamespace.
  ///
  /// In ru, this message translates to:
  /// **'Имя неймспейса'**
  String get fieldNamespace;

  /// No description provided for @fieldNamespaceHint.
  ///
  /// In ru, this message translates to:
  /// **'Как указано в конфиге сервера'**
  String get fieldNamespaceHint;

  /// No description provided for @fieldLabel.
  ///
  /// In ru, this message translates to:
  /// **'Название у меня'**
  String get fieldLabel;

  /// No description provided for @optional.
  ///
  /// In ru, this message translates to:
  /// **'необязательно'**
  String get optional;

  /// No description provided for @fieldColor.
  ///
  /// In ru, this message translates to:
  /// **'Цвет'**
  String get fieldColor;

  /// No description provided for @scanQr.
  ///
  /// In ru, this message translates to:
  /// **'Сканировать QR'**
  String get scanQr;

  /// No description provided for @next.
  ///
  /// In ru, this message translates to:
  /// **'Далее'**
  String get next;

  /// No description provided for @back.
  ///
  /// In ru, this message translates to:
  /// **'Назад'**
  String get back;

  /// No description provided for @cancel.
  ///
  /// In ru, this message translates to:
  /// **'Отмена'**
  String get cancel;

  /// No description provided for @retry.
  ///
  /// In ru, this message translates to:
  /// **'Повторить'**
  String get retry;

  /// No description provided for @close.
  ///
  /// In ru, this message translates to:
  /// **'Закрыть'**
  String get close;

  /// No description provided for @checkingServer.
  ///
  /// In ru, this message translates to:
  /// **'Проверяем сервер…'**
  String get checkingServer;

  /// No description provided for @tofuTitle.
  ///
  /// In ru, this message translates to:
  /// **'Самоподписанный сертификат'**
  String get tofuTitle;

  /// No description provided for @tofuBody.
  ///
  /// In ru, this message translates to:
  /// **'Сервер {host} использует сертификат, которому система не доверяет. Сверьте отпечаток с выводом docker compose exec buffer /buffer-server fingerprint на сервере.'**
  String tofuBody(String host);

  /// No description provided for @tofuNote.
  ///
  /// In ru, this message translates to:
  /// **'Отпечаток сохранится. Если сертификат сервера изменится, подключение будет заблокировано.'**
  String get tofuNote;

  /// No description provided for @tofuTrust.
  ///
  /// In ru, this message translates to:
  /// **'Доверять этому серверу'**
  String get tofuTrust;

  /// No description provided for @fieldPassword.
  ///
  /// In ru, this message translates to:
  /// **'Пароль неймспейса'**
  String get fieldPassword;

  /// No description provided for @fieldNewPassword.
  ///
  /// In ru, this message translates to:
  /// **'Новый пароль'**
  String get fieldNewPassword;

  /// No description provided for @fieldDeviceName.
  ///
  /// In ru, this message translates to:
  /// **'Имя этого устройства'**
  String get fieldDeviceName;

  /// No description provided for @fieldDeviceNameHint.
  ///
  /// In ru, this message translates to:
  /// **'Его увидят другие участники неймспейса'**
  String get fieldDeviceNameHint;

  /// No description provided for @passwordNote.
  ///
  /// In ru, this message translates to:
  /// **'Пароль не отправляется на сервер. Из него на устройстве вычисляются ключ входа и ключ подтверждения устройств.'**
  String get passwordNote;

  /// No description provided for @login.
  ///
  /// In ru, this message translates to:
  /// **'Войти'**
  String get login;

  /// No description provided for @later.
  ///
  /// In ru, this message translates to:
  /// **'Позже'**
  String get later;

  /// No description provided for @loginWithCountdown.
  ///
  /// In ru, this message translates to:
  /// **'Войти · {time}'**
  String loginWithCountdown(String time);

  /// No description provided for @phaseDeriving.
  ///
  /// In ru, this message translates to:
  /// **'Вычисляем ключ (Argon2id)…'**
  String get phaseDeriving;

  /// No description provided for @phaseLoggingIn.
  ///
  /// In ru, this message translates to:
  /// **'Вход…'**
  String get phaseLoggingIn;

  /// No description provided for @phaseFetchingKey.
  ///
  /// In ru, this message translates to:
  /// **'Получаем ключ шифрования…'**
  String get phaseFetchingKey;

  /// No description provided for @tooManyAttempts.
  ///
  /// In ru, this message translates to:
  /// **'Слишком много попыток.'**
  String get tooManyAttempts;

  /// No description provided for @retryIn.
  ///
  /// In ru, this message translates to:
  /// **'Повторите через {time}'**
  String retryIn(String time);

  /// No description provided for @tabBuffer.
  ///
  /// In ru, this message translates to:
  /// **'Буфер'**
  String get tabBuffer;

  /// No description provided for @tabHistory.
  ///
  /// In ru, this message translates to:
  /// **'История'**
  String get tabHistory;

  /// No description provided for @tabDevices.
  ///
  /// In ru, this message translates to:
  /// **'Устройства'**
  String get tabDevices;

  /// No description provided for @tabSettings.
  ///
  /// In ru, this message translates to:
  /// **'Настройки'**
  String get tabSettings;

  /// No description provided for @namespacesCaption.
  ///
  /// In ru, this message translates to:
  /// **'Неймспейсы'**
  String get namespacesCaption;

  /// No description provided for @namespaces.
  ///
  /// In ru, this message translates to:
  /// **'Неймспейсы'**
  String get namespaces;

  /// No description provided for @manageNamespaces.
  ///
  /// In ru, this message translates to:
  /// **'Управлять неймспейсами'**
  String get manageNamespaces;

  /// No description provided for @autoSyncOn.
  ///
  /// In ru, this message translates to:
  /// **'Автосинхронизация {copy} / {paste} включена'**
  String autoSyncOn(String copy, String paste);

  /// No description provided for @autoSyncOff.
  ///
  /// In ru, this message translates to:
  /// **'Автосинхронизация выключена'**
  String get autoSyncOff;

  /// No description provided for @autoSendChip.
  ///
  /// In ru, this message translates to:
  /// **'Автоотправка по'**
  String get autoSendChip;

  /// No description provided for @autoReceiveChip.
  ///
  /// In ru, this message translates to:
  /// **'Автоприём в'**
  String get autoReceiveChip;

  /// No description provided for @localClipboard.
  ///
  /// In ru, this message translates to:
  /// **'Мой буфер сейчас · {kind}'**
  String localClipboard(String kind);

  /// No description provided for @localSent.
  ///
  /// In ru, this message translates to:
  /// **'Отправлено'**
  String get localSent;

  /// No description provided for @localEmpty.
  ///
  /// In ru, this message translates to:
  /// **'Системный буфер пуст'**
  String get localEmpty;

  /// No description provided for @waitingTitle.
  ///
  /// In ru, this message translates to:
  /// **'Ждём ключ шифрования'**
  String get waitingTitle;

  /// No description provided for @waitingBody.
  ///
  /// In ru, this message translates to:
  /// **'Откройте OxwaldBuffer на любом другом устройстве в «{ns}» — ключ будет передан автоматически через защищённый обмен Диффи–Хеллмана.'**
  String waitingBody(String ns);

  /// No description provided for @waitingFingerprint.
  ///
  /// In ru, this message translates to:
  /// **'Отпечаток этого устройства'**
  String get waitingFingerprint;

  /// No description provided for @waitingWhy.
  ///
  /// In ru, this message translates to:
  /// **'Почему это нужно?'**
  String get waitingWhy;

  /// No description provided for @waitingWhyBody.
  ///
  /// In ru, this message translates to:
  /// **'Содержимое буфера шифруется ключом, которого нет у сервера. Новое устройство получает его только от другого вашего устройства, которое проверит, что вы знаете пароль неймспейса.'**
  String get waitingWhyBody;

  /// No description provided for @waitingRequest.
  ///
  /// In ru, this message translates to:
  /// **'Запросить ключ снова'**
  String get waitingRequest;

  /// No description provided for @historyTitle.
  ///
  /// In ru, this message translates to:
  /// **'История'**
  String get historyTitle;

  /// No description provided for @historyCount.
  ///
  /// In ru, this message translates to:
  /// **'{count} последних'**
  String historyCount(int count);

  /// No description provided for @historySearch.
  ///
  /// In ru, this message translates to:
  /// **'Поиск по истории'**
  String get historySearch;

  /// No description provided for @historySearchShort.
  ///
  /// In ru, this message translates to:
  /// **'Поиск'**
  String get historySearchShort;

  /// No description provided for @historyToday.
  ///
  /// In ru, this message translates to:
  /// **'Сегодня'**
  String get historyToday;

  /// No description provided for @historyYesterday.
  ///
  /// In ru, this message translates to:
  /// **'Вчера'**
  String get historyYesterday;

  /// No description provided for @historyEarlier.
  ///
  /// In ru, this message translates to:
  /// **'Ранее'**
  String get historyEarlier;

  /// No description provided for @historyCurrent.
  ///
  /// In ru, this message translates to:
  /// **'Сейчас в общем'**
  String get historyCurrent;

  /// No description provided for @historyEmpty.
  ///
  /// In ru, this message translates to:
  /// **'История пуста'**
  String get historyEmpty;

  /// No description provided for @historyEmptyHint.
  ///
  /// In ru, this message translates to:
  /// **'Здесь появятся клипы, которые отправляют участники «{ns}».'**
  String historyEmptyHint(String ns);

  /// No description provided for @historyNoMatches.
  ///
  /// In ru, this message translates to:
  /// **'Ничего не найдено'**
  String get historyNoMatches;

  /// No description provided for @historyCopy.
  ///
  /// In ru, this message translates to:
  /// **'Скопировать в буфер'**
  String get historyCopy;

  /// No description provided for @historyMakeCurrent.
  ///
  /// In ru, this message translates to:
  /// **'Сделать текущим'**
  String get historyMakeCurrent;

  /// No description provided for @historySaveImage.
  ///
  /// In ru, this message translates to:
  /// **'Сохранить картинку'**
  String get historySaveImage;

  /// No description provided for @historyOpen.
  ///
  /// In ru, this message translates to:
  /// **'Открыть'**
  String get historyOpen;

  /// No description provided for @historyDeleteAll.
  ///
  /// In ru, this message translates to:
  /// **'Удалить у всех'**
  String get historyDeleteAll;

  /// No description provided for @historyUploading.
  ///
  /// In ru, this message translates to:
  /// **'Отправка…'**
  String get historyUploading;

  /// No description provided for @historyUploadFailed.
  ///
  /// In ru, this message translates to:
  /// **'Не отправлено'**
  String get historyUploadFailed;

  /// No description provided for @deleteConfirmTitle.
  ///
  /// In ru, this message translates to:
  /// **'Удалить у всех?'**
  String get deleteConfirmTitle;

  /// No description provided for @deleteConfirmBody.
  ///
  /// In ru, this message translates to:
  /// **'Клип исчезнет из истории на всех устройствах неймспейса.'**
  String get deleteConfirmBody;

  /// No description provided for @delete.
  ///
  /// In ru, this message translates to:
  /// **'Удалить'**
  String get delete;

  /// No description provided for @thisDevice.
  ///
  /// In ru, this message translates to:
  /// **'Этот компьютер'**
  String get thisDevice;

  /// No description provided for @thisDeviceBadge.
  ///
  /// In ru, this message translates to:
  /// **'Это устройство'**
  String get thisDeviceBadge;

  /// No description provided for @imageDims.
  ///
  /// In ru, this message translates to:
  /// **'Изображение · {w}×{h}'**
  String imageDims(int w, int h);

  /// No description provided for @clipText.
  ///
  /// In ru, this message translates to:
  /// **'Текст'**
  String get clipText;

  /// No description provided for @clipImage.
  ///
  /// In ru, this message translates to:
  /// **'Изображение'**
  String get clipImage;

  /// No description provided for @metaFrom.
  ///
  /// In ru, this message translates to:
  /// **'От'**
  String get metaFrom;

  /// No description provided for @metaWhen.
  ///
  /// In ru, this message translates to:
  /// **'Когда'**
  String get metaWhen;

  /// No description provided for @metaSize.
  ///
  /// In ru, this message translates to:
  /// **'Размер'**
  String get metaSize;

  /// No description provided for @metaResolution.
  ///
  /// In ru, this message translates to:
  /// **'Разрешение'**
  String get metaResolution;

  /// No description provided for @metaEncryption.
  ///
  /// In ru, this message translates to:
  /// **'Шифрование'**
  String get metaEncryption;

  /// No description provided for @metaEncryptionValue.
  ///
  /// In ru, this message translates to:
  /// **'AES-256-GCM · эпоха {epoch}'**
  String metaEncryptionValue(int epoch);

  /// No description provided for @save.
  ///
  /// In ru, this message translates to:
  /// **'Сохранить'**
  String get save;

  /// No description provided for @saved.
  ///
  /// In ru, this message translates to:
  /// **'Сохранено'**
  String get saved;

  /// No description provided for @devicesTitle.
  ///
  /// In ru, this message translates to:
  /// **'Устройства'**
  String get devicesTitle;

  /// No description provided for @devicesTitleNs.
  ///
  /// In ru, this message translates to:
  /// **'Устройства · {ns}'**
  String devicesTitleNs(String ns);

  /// No description provided for @encTitle.
  ///
  /// In ru, this message translates to:
  /// **'Сквозное шифрование AES-256-GCM'**
  String get encTitle;

  /// No description provided for @encTitleShort.
  ///
  /// In ru, this message translates to:
  /// **'E2E AES-256-GCM'**
  String get encTitleShort;

  /// No description provided for @encEpoch.
  ///
  /// In ru, this message translates to:
  /// **'Эпоха ключа: {epoch}'**
  String encEpoch(int epoch);

  /// No description provided for @encEpochRotated.
  ///
  /// In ru, this message translates to:
  /// **'Эпоха ключа: {epoch} · последняя ротация {date}'**
  String encEpochRotated(int epoch, String date);

  /// No description provided for @rotateKey.
  ///
  /// In ru, this message translates to:
  /// **'Сменить ключ'**
  String get rotateKey;

  /// No description provided for @rotateConfirmTitle.
  ///
  /// In ru, this message translates to:
  /// **'Сменить ключ шифрования?'**
  String get rotateConfirmTitle;

  /// No description provided for @rotateConfirmBody.
  ///
  /// In ru, this message translates to:
  /// **'Будет создана новая эпоха ключа и разослана всем подтверждённым устройствам. Старые клипы останутся доступны.'**
  String get rotateConfirmBody;

  /// No description provided for @devicesCount.
  ///
  /// In ru, this message translates to:
  /// **'{total} устройств · {online} в сети'**
  String devicesCount(int total, int online);

  /// No description provided for @deviceOnline.
  ///
  /// In ru, this message translates to:
  /// **'в сети'**
  String get deviceOnline;

  /// No description provided for @deviceLastSeen.
  ///
  /// In ru, this message translates to:
  /// **'был {ago}'**
  String deviceLastSeen(String ago);

  /// No description provided for @deviceUnverified.
  ///
  /// In ru, this message translates to:
  /// **'Не подтверждено паролем'**
  String get deviceUnverified;

  /// No description provided for @deviceUnverifiedHint.
  ///
  /// In ru, this message translates to:
  /// **'Ключ не передаётся этому устройству'**
  String get deviceUnverifiedHint;

  /// No description provided for @deviceNeedsLogin.
  ///
  /// In ru, this message translates to:
  /// **'Нужен повторный вход'**
  String get deviceNeedsLogin;

  /// No description provided for @deviceRename.
  ///
  /// In ru, this message translates to:
  /// **'Переименовать'**
  String get deviceRename;

  /// No description provided for @deviceVerify.
  ///
  /// In ru, this message translates to:
  /// **'Сверить отпечаток'**
  String get deviceVerify;

  /// No description provided for @deviceRevoke.
  ///
  /// In ru, this message translates to:
  /// **'Отозвать доступ'**
  String get deviceRevoke;

  /// No description provided for @revokeTitle.
  ///
  /// In ru, this message translates to:
  /// **'Отозвать «{device}»?'**
  String revokeTitle(String device);

  /// No description provided for @revokeBody.
  ///
  /// In ru, this message translates to:
  /// **'Устройство потеряет доступ к «{ns}», ключ шифрования будет заменён на всех остальных устройствах. Если устройство украдено, также смените пароль неймспейса на сервере.'**
  String revokeBody(String ns);

  /// No description provided for @revoke.
  ///
  /// In ru, this message translates to:
  /// **'Отозвать'**
  String get revoke;

  /// No description provided for @rename.
  ///
  /// In ru, this message translates to:
  /// **'Переименовать'**
  String get rename;

  /// No description provided for @renameTitle.
  ///
  /// In ru, this message translates to:
  /// **'Новое имя устройства'**
  String get renameTitle;

  /// No description provided for @nsSettingsTitle.
  ///
  /// In ru, this message translates to:
  /// **'Настройки «{ns}»'**
  String nsSettingsTitle(String ns);

  /// No description provided for @nsSection.
  ///
  /// In ru, this message translates to:
  /// **'Неймспейс'**
  String get nsSection;

  /// No description provided for @nsLabel.
  ///
  /// In ru, this message translates to:
  /// **'Название'**
  String get nsLabel;

  /// No description provided for @nsColor.
  ///
  /// In ru, this message translates to:
  /// **'Цвет'**
  String get nsColor;

  /// No description provided for @nsServer.
  ///
  /// In ru, this message translates to:
  /// **'Сервер'**
  String get nsServer;

  /// No description provided for @nsServerName.
  ///
  /// In ru, this message translates to:
  /// **'Имя на сервере'**
  String get nsServerName;

  /// No description provided for @nsCert.
  ///
  /// In ru, this message translates to:
  /// **'Сертификат (SHA-256)'**
  String get nsCert;

  /// No description provided for @nsCertPinned.
  ///
  /// In ru, this message translates to:
  /// **'Закреплён'**
  String get nsCertPinned;

  /// No description provided for @nsCertCa.
  ///
  /// In ru, this message translates to:
  /// **'Проверен системой'**
  String get nsCertCa;

  /// No description provided for @nsThisDevice.
  ///
  /// In ru, this message translates to:
  /// **'Это устройство'**
  String get nsThisDevice;

  /// No description provided for @sessionSection.
  ///
  /// In ru, this message translates to:
  /// **'Сессия'**
  String get sessionSection;

  /// No description provided for @logout.
  ///
  /// In ru, this message translates to:
  /// **'Выйти'**
  String get logout;

  /// No description provided for @logoutHint.
  ///
  /// In ru, this message translates to:
  /// **'Ключи устройства сохранятся, для входа нужен пароль'**
  String get logoutHint;

  /// No description provided for @removeNs.
  ///
  /// In ru, this message translates to:
  /// **'Удалить неймспейс с устройства'**
  String get removeNs;

  /// No description provided for @removeNsHint.
  ///
  /// In ru, this message translates to:
  /// **'Стирает ключи, токены и кэш истории'**
  String get removeNsHint;

  /// No description provided for @removeConfirmTitle.
  ///
  /// In ru, this message translates to:
  /// **'Удалить «{ns}» с этого устройства?'**
  String removeConfirmTitle(String ns);

  /// No description provided for @removeConfirmBody.
  ///
  /// In ru, this message translates to:
  /// **'Устройство будет отозвано, ключи и кэш стёрты. Чтобы вернуться, понадобится пароль.'**
  String get removeConfirmBody;

  /// No description provided for @remove.
  ///
  /// In ru, this message translates to:
  /// **'Удалить'**
  String get remove;

  /// No description provided for @settingsTitle.
  ///
  /// In ru, this message translates to:
  /// **'Настройки'**
  String get settingsTitle;

  /// No description provided for @settingsSubtitle.
  ///
  /// In ru, this message translates to:
  /// **'Применяются ко всем неймспейсам'**
  String get settingsSubtitle;

  /// No description provided for @setSync.
  ///
  /// In ru, this message translates to:
  /// **'Синхронизация'**
  String get setSync;

  /// No description provided for @setLocalDelivery.
  ///
  /// In ru, this message translates to:
  /// **'Доставка по локальной сети'**
  String get setLocalDelivery;

  /// No description provided for @setLocalDeliveryHint.
  ///
  /// In ru, this message translates to:
  /// **'Клипы и файлы сразу уходят на устройства рядом (та же сеть Wi‑Fi) — даже без сервера'**
  String get setLocalDeliveryHint;

  /// No description provided for @setSendTelemetry.
  ///
  /// In ru, this message translates to:
  /// **'Отправлять отчёты об ошибках и метрики'**
  String get setSendTelemetry;

  /// No description provided for @setSendTelemetryHint.
  ///
  /// In ru, this message translates to:
  /// **'Сбои, ошибки и метрики скорости уходят на ваш сервер Buffer. Без содержимого буфера и имён файлов.'**
  String get setSendTelemetryHint;

  /// No description provided for @devicesNearby.
  ///
  /// In ru, this message translates to:
  /// **'Рядом по локальной сети: {n}'**
  String devicesNearby(int n);

  /// No description provided for @setBluetoothDelivery.
  ///
  /// In ru, this message translates to:
  /// **'Bluetooth'**
  String get setBluetoothDelivery;

  /// No description provided for @setBluetoothDeliveryHint.
  ///
  /// In ru, this message translates to:
  /// **'Тексты и небольшие файлы (до {size}) уходят на устройства рядом по Bluetooth, когда общей сети нет'**
  String setBluetoothDeliveryHint(String size);

  /// No description provided for @setBluetoothDenied.
  ///
  /// In ru, this message translates to:
  /// **'Нет разрешения на Bluetooth — разрешите его в настройках системы'**
  String get setBluetoothDenied;

  /// No description provided for @setBluetoothOff.
  ///
  /// In ru, this message translates to:
  /// **'Bluetooth выключен'**
  String get setBluetoothOff;

  /// No description provided for @devicesNearbyBluetooth.
  ///
  /// In ru, this message translates to:
  /// **'Рядом по Bluetooth: {n}'**
  String devicesNearbyBluetooth(int n);

  /// No description provided for @setAutoSend.
  ///
  /// In ru, this message translates to:
  /// **'Автоотправка при копировании'**
  String get setAutoSend;

  /// No description provided for @setAutoSendHint.
  ///
  /// In ru, this message translates to:
  /// **'Всё, что вы копируете ({copy}), уходит в общий буфер'**
  String setAutoSendHint(String copy);

  /// No description provided for @setAutoReceive.
  ///
  /// In ru, this message translates to:
  /// **'Автоприём в системный буфер'**
  String get setAutoReceive;

  /// No description provided for @setAutoReceiveHint.
  ///
  /// In ru, this message translates to:
  /// **'Новые клипы сразу доступны по {paste}'**
  String setAutoReceiveHint(String paste);

  /// No description provided for @setPrefer.
  ///
  /// In ru, this message translates to:
  /// **'Если в буфере и текст, и картинка'**
  String get setPrefer;

  /// No description provided for @setPreferImage.
  ///
  /// In ru, this message translates to:
  /// **'Картинка'**
  String get setPreferImage;

  /// No description provided for @setPreferText.
  ///
  /// In ru, this message translates to:
  /// **'Текст'**
  String get setPreferText;

  /// No description provided for @setSkipPasswordManagers.
  ///
  /// In ru, this message translates to:
  /// **'Не отправлять из менеджеров паролей'**
  String get setSkipPasswordManagers;

  /// No description provided for @setPause.
  ///
  /// In ru, this message translates to:
  /// **'Пауза синхронизации'**
  String get setPause;

  /// No description provided for @setPause5.
  ///
  /// In ru, this message translates to:
  /// **'5 м'**
  String get setPause5;

  /// No description provided for @setPause15.
  ///
  /// In ru, this message translates to:
  /// **'15 м'**
  String get setPause15;

  /// No description provided for @setPause60.
  ///
  /// In ru, this message translates to:
  /// **'1 ч'**
  String get setPause60;

  /// No description provided for @setResume.
  ///
  /// In ru, this message translates to:
  /// **'Возобновить'**
  String get setResume;

  /// No description provided for @setHotkeys.
  ///
  /// In ru, this message translates to:
  /// **'Горячие клавиши'**
  String get setHotkeys;

  /// No description provided for @hkPush.
  ///
  /// In ru, this message translates to:
  /// **'Вставить в общий'**
  String get hkPush;

  /// No description provided for @hkPull.
  ///
  /// In ru, this message translates to:
  /// **'Скопировать из общего'**
  String get hkPull;

  /// No description provided for @hkShow.
  ///
  /// In ru, this message translates to:
  /// **'Показать окно'**
  String get hkShow;

  /// No description provided for @hkRecording.
  ///
  /// In ru, this message translates to:
  /// **'Нажмите сочетание…'**
  String get hkRecording;

  /// No description provided for @setSystem.
  ///
  /// In ru, this message translates to:
  /// **'Система'**
  String get setSystem;

  /// No description provided for @setLaunchAtLogin.
  ///
  /// In ru, this message translates to:
  /// **'Запускать при входе'**
  String get setLaunchAtLogin;

  /// No description provided for @setNotifications.
  ///
  /// In ru, this message translates to:
  /// **'Уведомления о новых клипах'**
  String get setNotifications;

  /// No description provided for @setNotificationsAndroid.
  ///
  /// In ru, this message translates to:
  /// **'Уведомление с кнопкой «Скопировать»'**
  String get setNotificationsAndroid;

  /// No description provided for @setSound.
  ///
  /// In ru, this message translates to:
  /// **'Звук'**
  String get setSound;

  /// No description provided for @setMinimizeToTray.
  ///
  /// In ru, this message translates to:
  /// **'Сворачивать в трей при закрытии'**
  String get setMinimizeToTray;

  /// No description provided for @setAppearance.
  ///
  /// In ru, this message translates to:
  /// **'Внешний вид'**
  String get setAppearance;

  /// No description provided for @setTheme.
  ///
  /// In ru, this message translates to:
  /// **'Тема'**
  String get setTheme;

  /// No description provided for @themeSystem.
  ///
  /// In ru, this message translates to:
  /// **'Системная'**
  String get themeSystem;

  /// No description provided for @themeLight.
  ///
  /// In ru, this message translates to:
  /// **'Светлая'**
  String get themeLight;

  /// No description provided for @themeDark.
  ///
  /// In ru, this message translates to:
  /// **'Тёмная'**
  String get themeDark;

  /// No description provided for @setLanguage.
  ///
  /// In ru, this message translates to:
  /// **'Язык'**
  String get setLanguage;

  /// No description provided for @langRu.
  ///
  /// In ru, this message translates to:
  /// **'Русский'**
  String get langRu;

  /// No description provided for @langEn.
  ///
  /// In ru, this message translates to:
  /// **'English'**
  String get langEn;

  /// No description provided for @setStorage.
  ///
  /// In ru, this message translates to:
  /// **'Хранилище'**
  String get setStorage;

  /// No description provided for @setCache.
  ///
  /// In ru, this message translates to:
  /// **'Кэш истории'**
  String get setCache;

  /// No description provided for @setCacheHint.
  ///
  /// In ru, this message translates to:
  /// **'{size} · только на этом устройстве'**
  String setCacheHint(String size);

  /// No description provided for @clear.
  ///
  /// In ru, this message translates to:
  /// **'Очистить'**
  String get clear;

  /// No description provided for @aboutVersion.
  ///
  /// In ru, this message translates to:
  /// **'OxwaldBuffer {version}'**
  String aboutVersion(String version);

  /// No description provided for @aboutProtocol.
  ///
  /// In ru, this message translates to:
  /// **'Протокол v{v} · лицензии'**
  String aboutProtocol(int v);

  /// No description provided for @setGeneral.
  ///
  /// In ru, this message translates to:
  /// **'Общие'**
  String get setGeneral;

  /// No description provided for @sessionTitle.
  ///
  /// In ru, this message translates to:
  /// **'Требуется повторный вход'**
  String get sessionTitle;

  /// No description provided for @sessionTitleNs.
  ///
  /// In ru, this message translates to:
  /// **'Требуется повторный вход в «{ns}»'**
  String sessionTitleNs(String ns);

  /// No description provided for @sessionPasswordChanged.
  ///
  /// In ru, this message translates to:
  /// **'Пароль неймспейса «{ns}» был изменён администратором.'**
  String sessionPasswordChanged(String ns);

  /// No description provided for @sessionReused.
  ///
  /// In ru, this message translates to:
  /// **'Сессия «{ns}» завершена из соображений безопасности: токен был использован повторно.'**
  String sessionReused(String ns);

  /// No description provided for @sessionEnded.
  ///
  /// In ru, this message translates to:
  /// **'Сессия «{ns}» завершена. Войдите снова.'**
  String sessionEnded(String ns);

  /// No description provided for @sessionRevoked.
  ///
  /// In ru, this message translates to:
  /// **'Это устройство было отозвано. Войдите заново, чтобы зарегистрировать его снова.'**
  String get sessionRevoked;

  /// No description provided for @trayPush.
  ///
  /// In ru, this message translates to:
  /// **'Вставить в общий'**
  String get trayPush;

  /// No description provided for @trayPull.
  ///
  /// In ru, this message translates to:
  /// **'Скопировать из общего'**
  String get trayPull;

  /// No description provided for @trayNamespace.
  ///
  /// In ru, this message translates to:
  /// **'Неймспейс'**
  String get trayNamespace;

  /// No description provided for @trayAutoSend.
  ///
  /// In ru, this message translates to:
  /// **'Автоотправка'**
  String get trayAutoSend;

  /// No description provided for @trayAutoReceive.
  ///
  /// In ru, this message translates to:
  /// **'Автоприём'**
  String get trayAutoReceive;

  /// No description provided for @trayPause15.
  ///
  /// In ru, this message translates to:
  /// **'Пауза на 15 минут'**
  String get trayPause15;

  /// No description provided for @trayOpen.
  ///
  /// In ru, this message translates to:
  /// **'Открыть OxwaldBuffer'**
  String get trayOpen;

  /// No description provided for @trayQuit.
  ///
  /// In ru, this message translates to:
  /// **'Выйти из OxwaldBuffer'**
  String get trayQuit;

  /// No description provided for @trayEmpty.
  ///
  /// In ru, this message translates to:
  /// **'Общий буфер пуст'**
  String get trayEmpty;

  /// No description provided for @notifImage.
  ///
  /// In ru, this message translates to:
  /// **'Изображение'**
  String get notifImage;

  /// No description provided for @desktopNotifInClipboard.
  ///
  /// In ru, this message translates to:
  /// **'{preview} — уже в буфере, нажмите {paste}'**
  String desktopNotifInClipboard(String preview, String paste);

  /// No description provided for @timeNow.
  ///
  /// In ru, this message translates to:
  /// **'только что'**
  String get timeNow;

  /// No description provided for @timeMinutes.
  ///
  /// In ru, this message translates to:
  /// **'{n} мин назад'**
  String timeMinutes(int n);

  /// No description provided for @timeHours.
  ///
  /// In ru, this message translates to:
  /// **'{n} ч назад'**
  String timeHours(int n);

  /// No description provided for @timeDays.
  ///
  /// In ru, this message translates to:
  /// **'{n} дн назад'**
  String timeDays(int n);

  /// No description provided for @bytesB.
  ///
  /// In ru, this message translates to:
  /// **'{n} Б'**
  String bytesB(String n);

  /// No description provided for @bytesKB.
  ///
  /// In ru, this message translates to:
  /// **'{n} КБ'**
  String bytesKB(String n);

  /// No description provided for @bytesMB.
  ///
  /// In ru, this message translates to:
  /// **'{n} МБ'**
  String bytesMB(String n);

  /// No description provided for @toastMadeCurrent.
  ///
  /// In ru, this message translates to:
  /// **'Клип снова в общем буфере'**
  String get toastMadeCurrent;

  /// No description provided for @toastDeleted.
  ///
  /// In ru, this message translates to:
  /// **'Клип удалён у всех'**
  String get toastDeleted;

  /// No description provided for @toastRevoked.
  ///
  /// In ru, this message translates to:
  /// **'Доступ отозван'**
  String get toastRevoked;

  /// No description provided for @toastRenamed.
  ///
  /// In ru, this message translates to:
  /// **'Переименовано'**
  String get toastRenamed;

  /// No description provided for @toastRotated.
  ///
  /// In ru, this message translates to:
  /// **'Ключ шифрования заменён'**
  String get toastRotated;

  /// No description provided for @toastKeyRequested.
  ///
  /// In ru, this message translates to:
  /// **'Ключ запрошен у других устройств'**
  String get toastKeyRequested;

  /// No description provided for @toastLoggedOut.
  ///
  /// In ru, this message translates to:
  /// **'Вы вышли из неймспейса'**
  String get toastLoggedOut;

  /// No description provided for @toastRemoved.
  ///
  /// In ru, this message translates to:
  /// **'Неймспейс удалён с устройства'**
  String get toastRemoved;

  /// No description provided for @toastUpdated.
  ///
  /// In ru, this message translates to:
  /// **'Сохранено'**
  String get toastUpdated;

  /// No description provided for @errorMissingKey.
  ///
  /// In ru, this message translates to:
  /// **'Нет ключа шифрования для этого клипа'**
  String get errorMissingKey;

  /// No description provided for @showPassword.
  ///
  /// In ru, this message translates to:
  /// **'Показать пароль'**
  String get showPassword;

  /// No description provided for @hidePassword.
  ///
  /// In ru, this message translates to:
  /// **'Скрыть пароль'**
  String get hidePassword;

  /// No description provided for @more.
  ///
  /// In ru, this message translates to:
  /// **'Ещё'**
  String get more;

  /// No description provided for @s09NotFound.
  ///
  /// In ru, this message translates to:
  /// **'Клип больше недоступен'**
  String get s09NotFound;

  /// No description provided for @s09Zoom.
  ///
  /// In ru, this message translates to:
  /// **'Масштаб'**
  String get s09Zoom;

  /// No description provided for @toastDuplicate.
  ///
  /// In ru, this message translates to:
  /// **'Уже в «{ns}»'**
  String toastDuplicate(String ns);

  /// No description provided for @tabFiles.
  ///
  /// In ru, this message translates to:
  /// **'Файлы'**
  String get tabFiles;

  /// No description provided for @navFilesNew.
  ///
  /// In ru, this message translates to:
  /// **'{n, plural, one{{n} новый} other{{n} новых}}'**
  String navFilesNew(int n);

  /// No description provided for @bytesGB.
  ///
  /// In ru, this message translates to:
  /// **'{n} ГБ'**
  String bytesGB(String n);

  /// No description provided for @filesCount.
  ///
  /// In ru, this message translates to:
  /// **'{n, plural, one{{n} файл} few{{n} файла} many{{n} файлов} other{{n} файла}}'**
  String filesCount(int n);

  /// No description provided for @daysCount.
  ///
  /// In ru, this message translates to:
  /// **'{n, plural, one{{n} день} few{{n} дня} many{{n} дней} other{{n} дня}}'**
  String daysCount(int n);

  /// No description provided for @filesTitle.
  ///
  /// In ru, this message translates to:
  /// **'Файлы'**
  String get filesTitle;

  /// No description provided for @filesTitleNs.
  ///
  /// In ru, this message translates to:
  /// **'Файлы · {ns}'**
  String filesTitleNs(String ns);

  /// No description provided for @filesKeptSub.
  ///
  /// In ru, this message translates to:
  /// **'{ns} · хранятся {days}'**
  String filesKeptSub(String ns, String days);

  /// No description provided for @filesSend.
  ///
  /// In ru, this message translates to:
  /// **'Отправить файл'**
  String get filesSend;

  /// No description provided for @filesDropHint.
  ///
  /// In ru, this message translates to:
  /// **'или перетащите файлы в окно'**
  String get filesDropHint;

  /// No description provided for @filesStorage.
  ///
  /// In ru, this message translates to:
  /// **'Хранилище'**
  String get filesStorage;

  /// No description provided for @filesStorageNs.
  ///
  /// In ru, this message translates to:
  /// **'Хранилище «{ns}»'**
  String filesStorageNs(String ns);

  /// No description provided for @filesQuotaOf.
  ///
  /// In ru, this message translates to:
  /// **'из {total}'**
  String filesQuotaOf(String total);

  /// No description provided for @filesQuotaCaption.
  ///
  /// In ru, this message translates to:
  /// **'Файлы хранятся {days} · до {max} на файл · имена и содержимое зашифрованы'**
  String filesQuotaCaption(String days, String max);

  /// No description provided for @filesQuotaLow.
  ///
  /// In ru, this message translates to:
  /// **'Почти нет места.'**
  String get filesQuotaLow;

  /// No description provided for @filesQuotaLowBody.
  ///
  /// In ru, this message translates to:
  /// **'Удалите старые файлы или дождитесь, пока они истекут.'**
  String get filesQuotaLowBody;

  /// No description provided for @filesEmpty.
  ///
  /// In ru, this message translates to:
  /// **'Файлов пока нет'**
  String get filesEmpty;

  /// No description provided for @filesEmptyHint.
  ///
  /// In ru, this message translates to:
  /// **'Отправьте файл кнопкой ниже или через «Поделиться → OxwaldBuffer» в любом приложении. Файлы видны всем устройствам «{ns}» {days}.'**
  String filesEmptyHint(String ns, String days);

  /// No description provided for @filesEmptyHintDesktop.
  ///
  /// In ru, this message translates to:
  /// **'Отправьте файл кнопкой выше или перетащите его в окно. Файлы видны всем устройствам «{ns}» {days}.'**
  String filesEmptyHintDesktop(String ns, String days);

  /// No description provided for @filesExpiresDays.
  ///
  /// In ru, this message translates to:
  /// **'удалится через {n} дн.'**
  String filesExpiresDays(int n);

  /// No description provided for @filesExpiresHours.
  ///
  /// In ru, this message translates to:
  /// **'удалится через {n} ч'**
  String filesExpiresHours(int n);

  /// No description provided for @filesInDays.
  ///
  /// In ru, this message translates to:
  /// **'через {n} дн.'**
  String filesInDays(int n);

  /// No description provided for @filesInHours.
  ///
  /// In ru, this message translates to:
  /// **'через {n} ч'**
  String filesInHours(int n);

  /// No description provided for @filesExpired.
  ///
  /// In ru, this message translates to:
  /// **'Срок хранения истёк'**
  String get filesExpired;

  /// No description provided for @filesUploading.
  ///
  /// In ru, this message translates to:
  /// **'Отправка {pct} % · {done} из {total}'**
  String filesUploading(String pct, String done, String total);

  /// No description provided for @filesDownloading.
  ///
  /// In ru, this message translates to:
  /// **'Скачивание {pct} % · {done} из {total}'**
  String filesDownloading(String pct, String done, String total);

  /// Download progress of a file coming directly from a nearby device (LAN), not the server.
  ///
  /// In ru, this message translates to:
  /// **'Скачивание по локальной сети {pct} % · {done} из {total}'**
  String filesDownloadingLocal(String pct, String done, String total);

  /// No description provided for @filesPercent.
  ///
  /// In ru, this message translates to:
  /// **'{pct} %'**
  String filesPercent(String pct);

  /// No description provided for @filesQueued.
  ///
  /// In ru, this message translates to:
  /// **'В очереди'**
  String get filesQueued;

  /// No description provided for @filesPaused.
  ///
  /// In ru, this message translates to:
  /// **'Прервано на {done} из {total} · продолжится при подключении'**
  String filesPaused(String done, String total);

  /// No description provided for @filesPausedShort.
  ///
  /// In ru, this message translates to:
  /// **'Прервано · ждём сеть'**
  String get filesPausedShort;

  /// No description provided for @filesFailed.
  ///
  /// In ru, this message translates to:
  /// **'Не удалось отправить'**
  String get filesFailed;

  /// No description provided for @filesDownloadFailed.
  ///
  /// In ru, this message translates to:
  /// **'Не удалось скачать'**
  String get filesDownloadFailed;

  /// No description provided for @filesNoKey.
  ///
  /// In ru, this message translates to:
  /// **'Нет ключа для этого файла'**
  String get filesNoKey;

  /// No description provided for @filesNoKeyName.
  ///
  /// In ru, this message translates to:
  /// **'Зашифрованный файл'**
  String get filesNoKeyName;

  /// No description provided for @filesNoKeyMeta.
  ///
  /// In ru, this message translates to:
  /// **'Нет ключа для этого файла · эпоха {epoch} · {size}'**
  String filesNoKeyMeta(String epoch, String size);

  /// No description provided for @filesNoKeyBody.
  ///
  /// In ru, this message translates to:
  /// **'Он зашифрован ключом эпохи {epoch}, которого нет на этом устройстве (оно добавлено позже ротации). Ключ запрошен у других устройств.'**
  String filesNoKeyBody(String epoch);

  /// No description provided for @filesCorrupted.
  ///
  /// In ru, this message translates to:
  /// **'Файл повреждён'**
  String get filesCorrupted;

  /// No description provided for @filesCorruptedBody.
  ///
  /// In ru, this message translates to:
  /// **'Метаданные не расшифровываются. Скачивание недоступно, файл можно удалить.'**
  String get filesCorruptedBody;

  /// No description provided for @filesThisPhone.
  ///
  /// In ru, this message translates to:
  /// **'Этот телефон'**
  String get filesThisPhone;

  /// No description provided for @filesActionDownload.
  ///
  /// In ru, this message translates to:
  /// **'Скачать'**
  String get filesActionDownload;

  /// No description provided for @filesActionDownloadTo.
  ///
  /// In ru, this message translates to:
  /// **'Скачать в…'**
  String get filesActionDownloadTo;

  /// No description provided for @filesActionOpen.
  ///
  /// In ru, this message translates to:
  /// **'Открыть'**
  String get filesActionOpen;

  /// No description provided for @filesActionReveal.
  ///
  /// In ru, this message translates to:
  /// **'Показать в папке'**
  String get filesActionReveal;

  /// No description provided for @filesActionResume.
  ///
  /// In ru, this message translates to:
  /// **'Продолжить'**
  String get filesActionResume;

  /// No description provided for @filesActionRetry.
  ///
  /// In ru, this message translates to:
  /// **'Повторить'**
  String get filesActionRetry;

  /// No description provided for @filesActionDelete.
  ///
  /// In ru, this message translates to:
  /// **'Удалить у всех'**
  String get filesActionDelete;

  /// No description provided for @filesActionDetails.
  ///
  /// In ru, this message translates to:
  /// **'Подробности'**
  String get filesActionDetails;

  /// No description provided for @filesActionShare.
  ///
  /// In ru, this message translates to:
  /// **'Поделиться…'**
  String get filesActionShare;

  /// No description provided for @filesActionCancel.
  ///
  /// In ru, this message translates to:
  /// **'Отменить'**
  String get filesActionCancel;

  /// No description provided for @filesActionRemove.
  ///
  /// In ru, this message translates to:
  /// **'Убрать из списка'**
  String get filesActionRemove;

  /// No description provided for @filesDeleteTitle.
  ///
  /// In ru, this message translates to:
  /// **'Удалить «{name}» у всех?'**
  String filesDeleteTitle(String name);

  /// No description provided for @filesDeleteBody.
  ///
  /// In ru, this message translates to:
  /// **'Файл будет удалён с сервера для всех устройств «{ns}». Уже скачанные копии останутся на устройствах.'**
  String filesDeleteBody(String ns);

  /// No description provided for @filesDetailsFrom.
  ///
  /// In ru, this message translates to:
  /// **'{ns} · от {device}'**
  String filesDetailsFrom(String ns, String device);

  /// No description provided for @filesMetaSize.
  ///
  /// In ru, this message translates to:
  /// **'Размер'**
  String get filesMetaSize;

  /// No description provided for @filesMetaSender.
  ///
  /// In ru, this message translates to:
  /// **'Отправитель'**
  String get filesMetaSender;

  /// No description provided for @filesMetaUploaded.
  ///
  /// In ru, this message translates to:
  /// **'Загружен'**
  String get filesMetaUploaded;

  /// No description provided for @filesMetaExpires.
  ///
  /// In ru, this message translates to:
  /// **'Удалится'**
  String get filesMetaExpires;

  /// No description provided for @filesMetaEncryption.
  ///
  /// In ru, this message translates to:
  /// **'Шифрование'**
  String get filesMetaEncryption;

  /// No description provided for @filesMetaSavesTo.
  ///
  /// In ru, this message translates to:
  /// **'Сохранится в'**
  String get filesMetaSavesTo;

  /// No description provided for @filesMetaSavedTo.
  ///
  /// In ru, this message translates to:
  /// **'Скачан в'**
  String get filesMetaSavedTo;

  /// No description provided for @filesEncryptionValue.
  ///
  /// In ru, this message translates to:
  /// **'AES-256-GCM · эпоха {epoch} · имя тоже зашифровано'**
  String filesEncryptionValue(String epoch);

  /// No description provided for @filesAskEachTime.
  ///
  /// In ru, this message translates to:
  /// **'Выбор при скачивании'**
  String get filesAskEachTime;

  /// No description provided for @filesSavedNote.
  ///
  /// In ru, this message translates to:
  /// **'Скачан в {path}'**
  String filesSavedNote(String path);

  /// No description provided for @filesDropOk.
  ///
  /// In ru, this message translates to:
  /// **'Отпустите, чтобы отправить в «{ns}»'**
  String filesDropOk(String ns);

  /// No description provided for @filesDropPartial.
  ///
  /// In ru, this message translates to:
  /// **'Отпустите, чтобы отправить {n} из {total}'**
  String filesDropPartial(String n, String total);

  /// No description provided for @filesDropNo.
  ///
  /// In ru, this message translates to:
  /// **'Этот файл нельзя отправить'**
  String get filesDropNo;

  /// No description provided for @filesDropSummary.
  ///
  /// In ru, this message translates to:
  /// **'{files} · {size} · свободно {free}'**
  String filesDropSummary(String files, String size, String free);

  /// No description provided for @filesDropFolder.
  ///
  /// In ru, this message translates to:
  /// **'Папки не поддерживаются — упакуйте в архив'**
  String get filesDropFolder;

  /// No description provided for @filesDropNote.
  ///
  /// In ru, this message translates to:
  /// **'Активный неймспейс · E2E, имена файлов тоже зашифрованы'**
  String get filesDropNote;

  /// No description provided for @filesDropTooLargeNote.
  ///
  /// In ru, this message translates to:
  /// **'Сожмите или разделите файл'**
  String get filesDropTooLargeNote;

  /// No description provided for @filesDropLogin.
  ///
  /// In ru, this message translates to:
  /// **'Сначала войдите в «{ns}»'**
  String filesDropLogin(String ns);

  /// No description provided for @filesDropWaitingKey.
  ///
  /// In ru, this message translates to:
  /// **'Ждём ключ шифрования'**
  String get filesDropWaitingKey;

  /// No description provided for @filesDropMore.
  ///
  /// In ru, this message translates to:
  /// **'+ ещё {n}'**
  String filesDropMore(String n);

  /// No description provided for @errorQuota.
  ///
  /// In ru, this message translates to:
  /// **'Недостаточно места в «{ns}»: свободно {free} из {total}'**
  String errorQuota(String ns, String free, String total);

  /// No description provided for @filesShareTitle.
  ///
  /// In ru, this message translates to:
  /// **'Отправить в OxwaldBuffer'**
  String get filesShareTitle;

  /// No description provided for @filesShareNamespace.
  ///
  /// In ru, this message translates to:
  /// **'Неймспейс'**
  String get filesShareNamespace;

  /// No description provided for @filesShareLogin.
  ///
  /// In ru, this message translates to:
  /// **'Требуется вход — откройте OxwaldBuffer'**
  String get filesShareLogin;

  /// No description provided for @filesShareFilesCaption.
  ///
  /// In ru, this message translates to:
  /// **'{files} · {size}'**
  String filesShareFilesCaption(String files, String size);

  /// No description provided for @filesShareSend.
  ///
  /// In ru, this message translates to:
  /// **'Отправить'**
  String get filesShareSend;

  /// No description provided for @filesShareSendSome.
  ///
  /// In ru, this message translates to:
  /// **'Отправить {n} из {total}'**
  String filesShareSendSome(String n, String total);

  /// No description provided for @filesShareTooLarge.
  ///
  /// In ru, this message translates to:
  /// **'{size} · больше {max}, не будет отправлен'**
  String filesShareTooLarge(String size, String max);

  /// No description provided for @filesShareQuota.
  ///
  /// In ru, this message translates to:
  /// **'Недостаточно места в «{ns}».'**
  String filesShareQuota(String ns);

  /// No description provided for @filesShareQuotaBody.
  ///
  /// In ru, this message translates to:
  /// **'Свободно {free} из {total}, нужно {need}.'**
  String filesShareQuotaBody(String free, String total, String need);

  /// No description provided for @filesShareOpenFiles.
  ///
  /// In ru, this message translates to:
  /// **'Открыть файлы «{ns}»'**
  String filesShareOpenFiles(String ns);

  /// No description provided for @filesShareNoNs.
  ///
  /// In ru, this message translates to:
  /// **'Сначала добавьте неймспейс'**
  String get filesShareNoNs;

  /// No description provided for @filesShareOpenApp.
  ///
  /// In ru, this message translates to:
  /// **'Открыть OxwaldBuffer'**
  String get filesShareOpenApp;

  /// No description provided for @filesShareAsClip.
  ///
  /// In ru, this message translates to:
  /// **'Отправить как клип'**
  String get filesShareAsClip;

  /// No description provided for @filesShareText.
  ///
  /// In ru, this message translates to:
  /// **'Текст из другого приложения можно отправить в общий буфер.'**
  String get filesShareText;

  /// No description provided for @settingsFiles.
  ///
  /// In ru, this message translates to:
  /// **'Файлы'**
  String get settingsFiles;

  /// No description provided for @settingsFilesFolder.
  ///
  /// In ru, this message translates to:
  /// **'Папка для загрузок'**
  String get settingsFilesFolder;

  /// No description provided for @settingsFilesChange.
  ///
  /// In ru, this message translates to:
  /// **'Изменить'**
  String get settingsFilesChange;

  /// No description provided for @settingsFilesAsk.
  ///
  /// In ru, this message translates to:
  /// **'Всегда спрашивать, куда сохранять'**
  String get settingsFilesAsk;

  /// No description provided for @settingsFilesAskHint.
  ///
  /// In ru, this message translates to:
  /// **'«Скачать» ведёт себя как «Скачать в…»'**
  String get settingsFilesAskHint;

  /// No description provided for @settingsFilesNotify.
  ///
  /// In ru, this message translates to:
  /// **'Уведомлять о новых файлах'**
  String get settingsFilesNotify;

  /// No description provided for @settingsFilesNotifyHint.
  ///
  /// In ru, this message translates to:
  /// **'Тост в окне, системное уведомление — когда окно скрыто'**
  String get settingsFilesNotifyHint;

  /// No description provided for @toastFileShared.
  ///
  /// In ru, this message translates to:
  /// **'{device} поделился файлом {name}'**
  String toastFileShared(String device, String name);

  /// No description provided for @toastFilesShared.
  ///
  /// In ru, this message translates to:
  /// **'{n, plural, one{{device} поделился {n} файлом} other{{device} поделился {n} файлами}}'**
  String toastFilesShared(int n, String device);

  /// No description provided for @toastFileSent.
  ///
  /// In ru, this message translates to:
  /// **'Файл отправлен в «{ns}»'**
  String toastFileSent(String ns);

  /// No description provided for @toastFilesSending.
  ///
  /// In ru, this message translates to:
  /// **'{n, plural, one{Отправка {n} файла в «{ns}»} other{Отправка {n} файлов в «{ns}»}}'**
  String toastFilesSending(int n, String ns);

  /// No description provided for @toastFileDownloaded.
  ///
  /// In ru, this message translates to:
  /// **'Скачано: {name}'**
  String toastFileDownloaded(String name);

  /// No description provided for @toastDownloadPaused.
  ///
  /// In ru, this message translates to:
  /// **'Загрузка прервана — продолжится при подключении'**
  String get toastDownloadPaused;

  /// No description provided for @toastFileDeleted.
  ///
  /// In ru, this message translates to:
  /// **'Файл удалён у всех'**
  String get toastFileDeleted;

  /// No description provided for @filesErrorGone.
  ///
  /// In ru, this message translates to:
  /// **'Файл удалён или срок хранения истёк'**
  String get filesErrorGone;

  /// No description provided for @filesErrorCorrupted.
  ///
  /// In ru, this message translates to:
  /// **'Файл повреждён и не сохранён'**
  String get filesErrorCorrupted;

  /// No description provided for @filesErrorIo.
  ///
  /// In ru, this message translates to:
  /// **'Не удалось прочитать или записать файл'**
  String get filesErrorIo;

  /// ERROR_REASON_STORAGE_FULL: the server disk is full (not the namespace quota)
  ///
  /// In ru, this message translates to:
  /// **'На сервере закончилось место'**
  String get errorStorageFull;

  /// No description provided for @filesErrorUnsupported.
  ///
  /// In ru, this message translates to:
  /// **'Сервер не поддерживает файлы'**
  String get filesErrorUnsupported;

  /// No description provided for @filesErrorInterrupted.
  ///
  /// In ru, this message translates to:
  /// **'Соединение прервано. Повторите позже'**
  String get filesErrorInterrupted;

  /// No description provided for @filesErrorOpen.
  ///
  /// In ru, this message translates to:
  /// **'Не удалось открыть файл'**
  String get filesErrorOpen;

  /// No description provided for @notifFileShared.
  ///
  /// In ru, this message translates to:
  /// **'{device} поделился файлом {name} · {size}'**
  String notifFileShared(String device, String name, String size);

  /// No description provided for @notifFilesShared.
  ///
  /// In ru, this message translates to:
  /// **'{n, plural, one{{device} поделился {n} файлом} other{{device} поделился {n} файлами}}'**
  String notifFilesShared(int n, String device);

  /// No description provided for @filesEpoch.
  ///
  /// In ru, this message translates to:
  /// **'эпоха {epoch}'**
  String filesEpoch(String epoch);

  /// No description provided for @filesDropFree.
  ///
  /// In ru, this message translates to:
  /// **'Свободно {free}'**
  String filesDropFree(String free);

  /// No description provided for @localConcealed.
  ///
  /// In ru, this message translates to:
  /// **'Скрыто (менеджер паролей)'**
  String get localConcealed;

  /// No description provided for @filesRiskyTitle.
  ///
  /// In ru, this message translates to:
  /// **'Открыть этот файл?'**
  String get filesRiskyTitle;

  /// No description provided for @filesRiskyBody.
  ///
  /// In ru, this message translates to:
  /// **'{name} может запускать программы или менять настройки этого устройства. Открывайте, только если доверяете отправителю и ждали этот файл.'**
  String filesRiskyBody(String name);

  /// No description provided for @filesRiskyOpen.
  ///
  /// In ru, this message translates to:
  /// **'Всё равно открыть'**
  String get filesRiskyOpen;

  /// No description provided for @errorWeakParams.
  ///
  /// In ru, this message translates to:
  /// **'Сервер требует небезопасные параметры пароля'**
  String get errorWeakParams;

  /// No description provided for @errorWeakParamsHint.
  ///
  /// In ru, this message translates to:
  /// **'Сервер запросил параметры Argon2 ниже безопасного минимума, поэтому пароль не использовался. Сервер может быть неправильно настроен или вредоносен — обратитесь к администратору.'**
  String get errorWeakParamsHint;

  /// No description provided for @paramsChangedTitle.
  ///
  /// In ru, this message translates to:
  /// **'Параметры пароля изменились'**
  String get paramsChangedTitle;

  /// No description provided for @paramsChangedBody.
  ///
  /// In ru, this message translates to:
  /// **'Параметры пароля на сервере изменились. Это ожидаемо, только если администратор сменил пароль неймспейса. Продолжить?'**
  String get paramsChangedBody;

  /// No description provided for @paramsChangedContinue.
  ///
  /// In ru, this message translates to:
  /// **'Продолжить'**
  String get paramsChangedContinue;

  /// No description provided for @textActionOpenLink.
  ///
  /// In ru, this message translates to:
  /// **'Открыть ссылку'**
  String get textActionOpenLink;

  /// No description provided for @textActionOpenHost.
  ///
  /// In ru, this message translates to:
  /// **'Открыть {host}'**
  String textActionOpenHost(String host);

  /// No description provided for @textActionCall.
  ///
  /// In ru, this message translates to:
  /// **'Позвонить'**
  String get textActionCall;

  /// No description provided for @textActionCallNumber.
  ///
  /// In ru, this message translates to:
  /// **'Позвонить {number}'**
  String textActionCallNumber(String number);

  /// No description provided for @textActionCopyNumber.
  ///
  /// In ru, this message translates to:
  /// **'Скопировать номер'**
  String get textActionCopyNumber;

  /// No description provided for @textActionCopyCode.
  ///
  /// In ru, this message translates to:
  /// **'Скопировать код {code}'**
  String textActionCopyCode(String code);

  /// No description provided for @toastCodeCopied.
  ///
  /// In ru, this message translates to:
  /// **'Код скопирован'**
  String get toastCodeCopied;

  /// No description provided for @toastNumberCopied.
  ///
  /// In ru, this message translates to:
  /// **'Номер скопирован'**
  String get toastNumberCopied;

  /// No description provided for @toastOpenFailed.
  ///
  /// In ru, this message translates to:
  /// **'Не удалось открыть'**
  String get toastOpenFailed;

  /// No description provided for @richRendered.
  ///
  /// In ru, this message translates to:
  /// **'Оформление'**
  String get richRendered;

  /// No description provided for @richSource.
  ///
  /// In ru, this message translates to:
  /// **'Исходник'**
  String get richSource;

  /// No description provided for @clipKindHtml.
  ///
  /// In ru, this message translates to:
  /// **'HTML'**
  String get clipKindHtml;

  /// No description provided for @clipKindMarkdown.
  ///
  /// In ru, this message translates to:
  /// **'Markdown'**
  String get clipKindMarkdown;

  /// No description provided for @richImageBlocked.
  ///
  /// In ru, this message translates to:
  /// **'Изображение не загружается'**
  String get richImageBlocked;

  /// No description provided for @setSecurity.
  ///
  /// In ru, this message translates to:
  /// **'Безопасность'**
  String get setSecurity;

  /// No description provided for @setBiometricLock.
  ///
  /// In ru, this message translates to:
  /// **'Блокировка биометрией'**
  String get setBiometricLock;

  /// No description provided for @setBiometricLockHint.
  ///
  /// In ru, this message translates to:
  /// **'Отпечаток, лицо или пароль устройства для просмотра истории'**
  String get setBiometricLockHint;

  /// No description provided for @setBiometricUnavailable.
  ///
  /// In ru, this message translates to:
  /// **'Недоступно: на этом устройстве не настроены биометрия или пароль'**
  String get setBiometricUnavailable;

  /// No description provided for @setLockAfter.
  ///
  /// In ru, this message translates to:
  /// **'Блокировать после ухода из приложения'**
  String get setLockAfter;

  /// No description provided for @lockImmediately.
  ///
  /// In ru, this message translates to:
  /// **'Сразу'**
  String get lockImmediately;

  /// No description provided for @lock1m.
  ///
  /// In ru, this message translates to:
  /// **'1 мин'**
  String get lock1m;

  /// No description provided for @lock5m.
  ///
  /// In ru, this message translates to:
  /// **'5 мин'**
  String get lock5m;

  /// No description provided for @lock15m.
  ///
  /// In ru, this message translates to:
  /// **'15 мин'**
  String get lock15m;

  /// No description provided for @lockTitle.
  ///
  /// In ru, this message translates to:
  /// **'Приложение заблокировано'**
  String get lockTitle;

  /// No description provided for @lockBody.
  ///
  /// In ru, this message translates to:
  /// **'История и содержимое клипов скрыты. Синхронизация и меню в трее продолжают работать.'**
  String get lockBody;

  /// No description provided for @lockUnlock.
  ///
  /// In ru, this message translates to:
  /// **'Разблокировать'**
  String get lockUnlock;

  /// No description provided for @lockReason.
  ///
  /// In ru, this message translates to:
  /// **'Разблокируйте, чтобы увидеть буфер'**
  String get lockReason;

  /// No description provided for @lockEnableReason.
  ///
  /// In ru, this message translates to:
  /// **'Подтвердите, чтобы включить блокировку'**
  String get lockEnableReason;

  /// No description provided for @lockFailed.
  ///
  /// In ru, this message translates to:
  /// **'Не удалось подтвердить личность'**
  String get lockFailed;

  /// No description provided for @trayLocked.
  ///
  /// In ru, this message translates to:
  /// **'Заблокировано'**
  String get trayLocked;

  /// No description provided for @durSeconds.
  ///
  /// In ru, this message translates to:
  /// **'{n} с'**
  String durSeconds(int n);

  /// No description provided for @durMinutes.
  ///
  /// In ru, this message translates to:
  /// **'{n} мин'**
  String durMinutes(int n);

  /// No description provided for @toastPushedSecret.
  ///
  /// In ru, this message translates to:
  /// **'Секрет отправлен в «{ns}» · исчезнет через {time}'**
  String toastPushedSecret(String ns, String time);

  /// No description provided for @toastPushedPlain.
  ///
  /// In ru, this message translates to:
  /// **'Отправлено без форматирования: слишком большой или сервер не поддерживает'**
  String get toastPushedPlain;

  /// No description provided for @toastPushedNotSecret.
  ///
  /// In ru, this message translates to:
  /// **'Отправлено как обычный клип: сервер не поддерживает секреты'**
  String get toastPushedNotSecret;

  /// No description provided for @toastPulledSecret.
  ///
  /// In ru, this message translates to:
  /// **'Скопировано · буфер очистится через {time}'**
  String toastPulledSecret(String time);

  /// No description provided for @toastPinned.
  ///
  /// In ru, this message translates to:
  /// **'Закреплено для всех'**
  String get toastPinned;

  /// No description provided for @toastUnpinned.
  ///
  /// In ru, this message translates to:
  /// **'Откреплено'**
  String get toastUnpinned;

  /// No description provided for @errorTooManyPinned.
  ///
  /// In ru, this message translates to:
  /// **'Можно закрепить не больше {max} клипов — сначала открепите лишние'**
  String errorTooManyPinned(int max);

  /// No description provided for @errorPinningUnsupported.
  ///
  /// In ru, this message translates to:
  /// **'Сервер не поддерживает закрепление'**
  String get errorPinningUnsupported;

  /// No description provided for @pinAction.
  ///
  /// In ru, this message translates to:
  /// **'Закрепить'**
  String get pinAction;

  /// No description provided for @unpinAction.
  ///
  /// In ru, this message translates to:
  /// **'Открепить'**
  String get unpinAction;

  /// No description provided for @historyPinned.
  ///
  /// In ru, this message translates to:
  /// **'Закреплённые'**
  String get historyPinned;

  /// No description provided for @pinnedHint.
  ///
  /// In ru, this message translates to:
  /// **'Закреплён: не удаляется при переполнении истории'**
  String get pinnedHint;

  /// No description provided for @actionPushSecret.
  ///
  /// In ru, this message translates to:
  /// **'Отправить как секрет'**
  String get actionPushSecret;

  /// No description provided for @actionPushSecretHint.
  ///
  /// In ru, this message translates to:
  /// **'Исчезнет со всех устройств через {time}'**
  String actionPushSecretHint(String time);

  /// No description provided for @actionPushMore.
  ///
  /// In ru, this message translates to:
  /// **'Долгое нажатие — другие варианты отправки'**
  String get actionPushMore;

  /// No description provided for @secretBadge.
  ///
  /// In ru, this message translates to:
  /// **'Секрет'**
  String get secretBadge;

  /// No description provided for @secretExpiresIn.
  ///
  /// In ru, this message translates to:
  /// **'исчезнет через {time}'**
  String secretExpiresIn(String time);

  /// No description provided for @secretReveal.
  ///
  /// In ru, this message translates to:
  /// **'Нажмите, чтобы показать'**
  String get secretReveal;

  /// No description provided for @secretHide.
  ///
  /// In ru, this message translates to:
  /// **'Скрыть'**
  String get secretHide;

  /// No description provided for @clipSecretPreview.
  ///
  /// In ru, this message translates to:
  /// **'Секретный клип'**
  String get clipSecretPreview;

  /// No description provided for @secretHint.
  ///
  /// In ru, this message translates to:
  /// **'Самоуничтожающийся клип: не сохраняется на диск, скрыт от менеджеров буфера, буфер обмена очищается автоматически'**
  String get secretHint;

  /// No description provided for @sigVerified.
  ///
  /// In ru, this message translates to:
  /// **'Подписано'**
  String get sigVerified;

  /// No description provided for @sigUnverified.
  ///
  /// In ru, this message translates to:
  /// **'Без подписи'**
  String get sigUnverified;

  /// No description provided for @sigInvalid.
  ///
  /// In ru, this message translates to:
  /// **'Подпись неверна'**
  String get sigInvalid;

  /// No description provided for @sigVerifiedHint.
  ///
  /// In ru, this message translates to:
  /// **'Подпись отправителя проверена: содержимое не менялось по дороге'**
  String get sigVerifiedHint;

  /// No description provided for @sigUnverifiedHint.
  ///
  /// In ru, this message translates to:
  /// **'Подпись не проверить: отправитель на версии до 1.4 или его ключ подписи сейчас не проверить'**
  String get sigUnverifiedHint;

  /// No description provided for @sigInvalidHint.
  ///
  /// In ru, this message translates to:
  /// **'Подпись не сходится: содержимое могло быть подменено. Автоматически не копируется'**
  String get sigInvalidHint;

  /// No description provided for @bannerSigInvalid.
  ///
  /// In ru, this message translates to:
  /// **'Подпись недействительна.'**
  String get bannerSigInvalid;

  /// No description provided for @bannerSigInvalidHint.
  ///
  /// In ru, this message translates to:
  /// **'Клип мог быть подменён сервером или злоумышленником. Автоматически он не копируется — проверьте содержимое перед использованием.'**
  String get bannerSigInvalidHint;

  /// No description provided for @bannerFileSigInvalidHint.
  ///
  /// In ru, this message translates to:
  /// **'Файл мог быть подменён. Не открывайте его, если не уверены в отправителе.'**
  String get bannerFileSigInvalidHint;

  /// No description provided for @devSigningVerified.
  ///
  /// In ru, this message translates to:
  /// **'Подпись: ключ подтверждён'**
  String get devSigningVerified;

  /// No description provided for @devSigningNone.
  ///
  /// In ru, this message translates to:
  /// **'Подпись: нет (версия до 1.4)'**
  String get devSigningNone;

  /// No description provided for @devSigningInvalid.
  ///
  /// In ru, this message translates to:
  /// **'Ключ подписи не подтверждён паролем'**
  String get devSigningInvalid;

  /// No description provided for @devSigningUnverifiable.
  ///
  /// In ru, this message translates to:
  /// **'Подпись: сейчас не проверить'**
  String get devSigningUnverifiable;

  /// No description provided for @bannerSigningInvalid.
  ///
  /// In ru, this message translates to:
  /// **'Ключ подписи не подтверждён.'**
  String get bannerSigningInvalid;

  /// No description provided for @bannerSigningInvalidHint.
  ///
  /// In ru, this message translates to:
  /// **'Клипы и файлы такого устройства помечаются как недействительные. Если вы его не узнаёте — отзовите доступ.'**
  String get bannerSigningInvalidHint;

  /// No description provided for @nsInfoTitle.
  ///
  /// In ru, this message translates to:
  /// **'Шифрование и возможности'**
  String get nsInfoTitle;

  /// No description provided for @nsInfoHint.
  ///
  /// In ru, this message translates to:
  /// **'Задаются администратором сервера и обновляются сразу'**
  String get nsInfoHint;

  /// No description provided for @nsInfoHideMetadata.
  ///
  /// In ru, this message translates to:
  /// **'Скрытие метаданных'**
  String get nsInfoHideMetadata;

  /// No description provided for @nsInfoHideMetadataHint.
  ///
  /// In ru, this message translates to:
  /// **'Сервер не видит тип и точный размер клипов'**
  String get nsInfoHideMetadataHint;

  /// No description provided for @nsInfoRotation.
  ///
  /// In ru, this message translates to:
  /// **'Автосмена ключа'**
  String get nsInfoRotation;

  /// No description provided for @nsInfoRotationEvery.
  ///
  /// In ru, this message translates to:
  /// **'каждые {n} дн.'**
  String nsInfoRotationEvery(int n);

  /// No description provided for @nsInfoEpoch.
  ///
  /// In ru, this message translates to:
  /// **'Текущая эпоха ключа'**
  String get nsInfoEpoch;

  /// No description provided for @nsInfoEpochValue.
  ///
  /// In ru, this message translates to:
  /// **'{epoch} · создана {age}'**
  String nsInfoEpochValue(int epoch, String age);

  /// No description provided for @nsInfoPinned.
  ///
  /// In ru, this message translates to:
  /// **'Закреплённые клипы'**
  String get nsInfoPinned;

  /// No description provided for @nsInfoPinnedValue.
  ///
  /// In ru, this message translates to:
  /// **'до {n}'**
  String nsInfoPinnedValue(int n);

  /// No description provided for @nsInfoResume.
  ///
  /// In ru, this message translates to:
  /// **'Докачка файлов'**
  String get nsInfoResume;

  /// No description provided for @nsInfoSigning.
  ///
  /// In ru, this message translates to:
  /// **'Подпись содержимого'**
  String get nsInfoSigning;

  /// No description provided for @nsInfoRich.
  ///
  /// In ru, this message translates to:
  /// **'Форматированный текст и секреты'**
  String get nsInfoRich;

  /// No description provided for @nsInfoOn.
  ///
  /// In ru, this message translates to:
  /// **'Вкл'**
  String get nsInfoOn;

  /// No description provided for @nsInfoOff.
  ///
  /// In ru, this message translates to:
  /// **'Выкл'**
  String get nsInfoOff;

  /// No description provided for @nsInfoSupported.
  ///
  /// In ru, this message translates to:
  /// **'Поддерживается'**
  String get nsInfoSupported;

  /// No description provided for @nsInfoUnsupported.
  ///
  /// In ru, this message translates to:
  /// **'Не поддерживается'**
  String get nsInfoUnsupported;

  /// No description provided for @nsInfoOldServer.
  ///
  /// In ru, this message translates to:
  /// **'Сервер версии до 1.2: закрепление, секретные клипы, подписи и докачка недоступны'**
  String get nsInfoOldServer;

  /// No description provided for @setClipboard.
  ///
  /// In ru, this message translates to:
  /// **'Буфер обмена'**
  String get setClipboard;

  /// No description provided for @setSendRichText.
  ///
  /// In ru, this message translates to:
  /// **'Отправлять форматированный текст (HTML)'**
  String get setSendRichText;

  /// No description provided for @setSendRichTextHint.
  ///
  /// In ru, this message translates to:
  /// **'Обычный текст — если HTML велик или сервер старый'**
  String get setSendRichTextHint;

  /// No description provided for @setSendConcealedAsSecret.
  ///
  /// In ru, this message translates to:
  /// **'Отправлять как самоуничтожающийся'**
  String get setSendConcealedAsSecret;

  /// No description provided for @setSendConcealedAsSecretHint.
  ///
  /// In ru, this message translates to:
  /// **'Содержимое менеджеров паролей уходит секретным клипом'**
  String get setSendConcealedAsSecretHint;

  /// No description provided for @setSecretLifetime.
  ///
  /// In ru, this message translates to:
  /// **'Время жизни секретного клипа'**
  String get setSecretLifetime;

  /// No description provided for @setClearClipboardAfter.
  ///
  /// In ru, this message translates to:
  /// **'Очищать буфер после секрета через'**
  String get setClearClipboardAfter;

  /// No description provided for @filesPausedResume.
  ///
  /// In ru, this message translates to:
  /// **'Приостановлено на {done} из {total} · продолжится автоматически'**
  String filesPausedResume(String done, String total);

  /// No description provided for @filesPausedResumeShort.
  ///
  /// In ru, this message translates to:
  /// **'Приостановлено · продолжится'**
  String get filesPausedResumeShort;

  /// No description provided for @filesMetaSignature.
  ///
  /// In ru, this message translates to:
  /// **'Подпись'**
  String get filesMetaSignature;

  /// No description provided for @sigRevoked.
  ///
  /// In ru, this message translates to:
  /// **'Отозванное устройство'**
  String get sigRevoked;

  /// No description provided for @sigRevokedHint.
  ///
  /// In ru, this message translates to:
  /// **'Подпись верна, но устройство отправителя отозвано: его ключи могут быть у чужих. Автоматически не копируется'**
  String get sigRevokedHint;

  /// No description provided for @bannerSigRevoked.
  ///
  /// In ru, this message translates to:
  /// **'Отправлено отозванным устройством.'**
  String get bannerSigRevoked;

  /// No description provided for @bannerSigRevokedHint.
  ///
  /// In ru, this message translates to:
  /// **'Подпись верна, но это устройство было отозвано — его ключи могли попасть к посторонним. Автоматически клип не копируется, проверьте содержимое.'**
  String get bannerSigRevokedHint;

  /// No description provided for @sigMissing.
  ///
  /// In ru, this message translates to:
  /// **'Нет подписи'**
  String get sigMissing;

  /// No description provided for @sigMissingHint.
  ///
  /// In ru, this message translates to:
  /// **'Устройство отправителя подписывает содержимое, но это пришло без подписи: его могли подменить. Автоматически не копируется'**
  String get sigMissingHint;

  /// No description provided for @bannerSigMissing.
  ///
  /// In ru, this message translates to:
  /// **'Подпись отсутствует.'**
  String get bannerSigMissing;

  /// No description provided for @bannerSigMissingHint.
  ///
  /// In ru, this message translates to:
  /// **'У устройства отправителя есть ключ подписи, но клип пришёл без подписи — его мог подменить сервер или злоумышленник. Автоматически он не копируется, проверьте содержимое.'**
  String get bannerSigMissingHint;

  /// No description provided for @bannerFileSigMissingHint.
  ///
  /// In ru, this message translates to:
  /// **'У устройства отправителя есть ключ подписи, но файл пришёл без подписи — его мог подменить сервер или злоумышленник. Не открывайте его, если не уверены в отправителе.'**
  String get bannerFileSigMissingHint;

  /// No description provided for @bannerDowngrade.
  ///
  /// In ru, this message translates to:
  /// **'Сервер перестал сообщать о поддержке подписей.'**
  String get bannerDowngrade;

  /// No description provided for @bannerDowngradeHint.
  ///
  /// In ru, this message translates to:
  /// **'Раньше он поддерживал подписи (1.2). Клипы от устройств с ключом подписи, пришедшие без подписи, помечаются и автоматически не копируются. Уточните у администратора сервера.'**
  String get bannerDowngradeHint;

  /// No description provided for @bannerFileSigRevokedHint.
  ///
  /// In ru, this message translates to:
  /// **'Файл подписан отозванным устройством. Не открывайте его, если не уверены в отправителе.'**
  String get bannerFileSigRevokedHint;

  /// No description provided for @toastUntrustedNotCopied.
  ///
  /// In ru, this message translates to:
  /// **'Не скопировано: подпись последнего клипа вызывает сомнения. Откройте его, чтобы проверить'**
  String get toastUntrustedNotCopied;

  /// No description provided for @toastQueuedSecretDropped.
  ///
  /// In ru, this message translates to:
  /// **'Секрет не отправлен: сервер больше не поддерживает секретные клипы'**
  String get toastQueuedSecretDropped;

  /// No description provided for @notifLockedBody.
  ///
  /// In ru, this message translates to:
  /// **'Новый клип'**
  String get notifLockedBody;

  /// No description provided for @quickActionLocked.
  ///
  /// In ru, this message translates to:
  /// **'Разблокируйте OxwaldBuffer, чтобы скопировать клип'**
  String get quickActionLocked;

  /// No description provided for @accountTab.
  ///
  /// In ru, this message translates to:
  /// **'Аккаунт'**
  String get accountTab;

  /// No description provided for @accountSignIn.
  ///
  /// In ru, this message translates to:
  /// **'Вход в OxwaldPass'**
  String get accountSignIn;

  /// No description provided for @accountUsePass.
  ///
  /// In ru, this message translates to:
  /// **'Открыть OxwaldPass'**
  String get accountUsePass;

  /// No description provided for @accountUsePassword.
  ///
  /// In ru, this message translates to:
  /// **'Войти с паролем'**
  String get accountUsePassword;

  /// No description provided for @accountUsePasskey.
  ///
  /// In ru, this message translates to:
  /// **'Войти с ключом доступа'**
  String get accountUsePasskey;

  /// No description provided for @accountUseQr.
  ///
  /// In ru, this message translates to:
  /// **'Войти по QR-коду'**
  String get accountUseQr;

  /// No description provided for @accountQrHelp.
  ///
  /// In ru, this message translates to:
  /// **'Отсканируйте код на другом устройстве и подтвердите вход.'**
  String get accountQrHelp;

  /// No description provided for @accountIdentifier.
  ///
  /// In ru, this message translates to:
  /// **'Логин или почта'**
  String get accountIdentifier;

  /// No description provided for @accountPassword.
  ///
  /// In ru, this message translates to:
  /// **'Пароль'**
  String get accountPassword;

  /// No description provided for @accountTotp.
  ///
  /// In ru, this message translates to:
  /// **'Код двухфакторной защиты'**
  String get accountTotp;

  /// No description provided for @accountSignOut.
  ///
  /// In ru, this message translates to:
  /// **'Выйти из аккаунта'**
  String get accountSignOut;

  /// No description provided for @accountNotifyClips.
  ///
  /// In ru, this message translates to:
  /// **'Уведомлять о новых клипах'**
  String get accountNotifyClips;

  /// No description provided for @accountVault.
  ///
  /// In ru, this message translates to:
  /// **'Синхронизация настроек через OxwaldVault'**
  String get accountVault;

  /// No description provided for @accountVaultKey.
  ///
  /// In ru, this message translates to:
  /// **'Ключ восстановления'**
  String get accountVaultKey;

  /// No description provided for @accountVaultHelp.
  ///
  /// In ru, this message translates to:
  /// **'Сохраните этот ключ. Введите его на других устройствах, чтобы синхронизировать настройки уведомлений.'**
  String get accountVaultHelp;

  /// No description provided for @accountVaultFailed.
  ///
  /// In ru, this message translates to:
  /// **'OxwaldVault не смог открыть настройки с этим ключом.'**
  String get accountVaultFailed;

  /// No description provided for @accountFileHandedOff.
  ///
  /// In ru, this message translates to:
  /// **'Выбранный файл открыт в приложении для передачи'**
  String get accountFileHandedOff;

  /// No description provided for @accountGroups.
  ///
  /// In ru, this message translates to:
  /// **'Пространства'**
  String get accountGroups;

  /// No description provided for @accountHideSpace.
  ///
  /// In ru, this message translates to:
  /// **'Убрать с этого устройства'**
  String get accountHideSpace;

  /// No description provided for @accountShowSpace.
  ///
  /// In ru, this message translates to:
  /// **'Вернуть на это устройство'**
  String get accountShowSpace;

  /// No description provided for @accountHiddenSpace.
  ///
  /// In ru, this message translates to:
  /// **'Убрано с этого устройства'**
  String get accountHiddenSpace;

  /// No description provided for @accountCreateFamily.
  ///
  /// In ru, this message translates to:
  /// **'Создать семью'**
  String get accountCreateFamily;

  /// No description provided for @accountCreateTeam.
  ///
  /// In ru, this message translates to:
  /// **'Создать команду'**
  String get accountCreateTeam;

  /// No description provided for @accountPersonal.
  ///
  /// In ru, this message translates to:
  /// **'Личное'**
  String get accountPersonal;

  /// No description provided for @accountUnavailable.
  ///
  /// In ru, this message translates to:
  /// **'Не удалось подключиться к OxwaldPass. Попробуйте ещё раз.'**
  String get accountUnavailable;

  /// No description provided for @accountDeviceRevoked.
  ///
  /// In ru, this message translates to:
  /// **'Доступ с устройства отозван. Войдите снова, чтобы зарегистрировать устройство.'**
  String get accountDeviceRevoked;

  /// No description provided for @accountPassUnavailable.
  ///
  /// In ru, this message translates to:
  /// **'Откройте установленное приложение OxwaldPass и попробуйте ещё раз.'**
  String get accountPassUnavailable;

  /// No description provided for @accountPasskeyUnavailable.
  ///
  /// In ru, this message translates to:
  /// **'Ключ доступа недоступен на этом устройстве.'**
  String get accountPasskeyUnavailable;

  /// No description provided for @accountInvalidCredentials.
  ///
  /// In ru, this message translates to:
  /// **'Проверьте данные для входа и код двухфакторной защиты.'**
  String get accountInvalidCredentials;

  /// No description provided for @accountDenied.
  ///
  /// In ru, this message translates to:
  /// **'Вход отклонён.'**
  String get accountDenied;

  /// No description provided for @accountExpired.
  ///
  /// In ru, this message translates to:
  /// **'Срок действия кода истёк. Запросите новый код.'**
  String get accountExpired;
}

class _AppLocalizationsDelegate
    extends LocalizationsDelegate<AppLocalizations> {
  const _AppLocalizationsDelegate();

  @override
  Future<AppLocalizations> load(Locale locale) {
    return SynchronousFuture<AppLocalizations>(lookupAppLocalizations(locale));
  }

  @override
  bool isSupported(Locale locale) =>
      <String>['en', 'ru'].contains(locale.languageCode);

  @override
  bool shouldReload(_AppLocalizationsDelegate old) => false;
}

AppLocalizations lookupAppLocalizations(Locale locale) {
  // Lookup logic when only language code is specified.
  switch (locale.languageCode) {
    case 'en':
      return AppLocalizationsEn();
    case 'ru':
      return AppLocalizationsRu();
  }

  throw FlutterError(
    'AppLocalizations.delegate failed to load unsupported locale "$locale". This is likely '
    'an issue with the localizations generation tool. Please file an issue '
    'on GitHub with a reproducible sample app and the gen-l10n configuration '
    'that was used.',
  );
}
