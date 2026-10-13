# Buffer — синхронизация буфера обмена с E2E-шифрованием

Кроссплатформенное приложение для общего буфера обмена. Сервер (Go) поднимается одной командой
`docker compose up` — нужно только заполнить один JSON-файл со списком неймспейсов
(см. [§6.1](#61-развёртывание-один-json--docker-compose-up)). К серверу подключается любое число
клиентов (Flutter: macOS, Windows, Linux, Android, iOS). Участники одного **неймспейса** делят общий буфер: кнопка **«Вставить»** отправляет
содержимое локального буфера, кнопка **«Скопировать»** кладёт в локальный буфер последнее
содержимое, отправленное любым участником. Передаются текст и изображения, а также файлы — через отдельную
зашифрованную ленту файлов (§7.5). На ПК работают
привычные `Ctrl/Cmd+C` и `Ctrl/Cmd+V`.

Сервер **никогда не видит содержимое**: всё шифруется на клиентах AES-256-GCM ключом неймспейса,
который распространяется между устройствами через X25519 (Диффи–Хеллман). Сервер не знает и пароль
неймспейса — только производный от него верификатор.

> Статус: **этап планирования**. Этот документ — техническое задание и план выполнения.
> Дизайн всех экранов: [design/DESIGN.md](design/DESIGN.md) и интерактивные макеты
> [design/mockups.html](design/mockups.html).

---

## Содержание

1. [Термины](#1-термины)
2. [Архитектура](#2-архитектура)
3. [Криптография и безопасность](#3-криптография-и-безопасность)
4. [Авторизация: JWT + refresh](#4-авторизация-jwt--refresh)
5. [gRPC API (контракт)](#5-grpc-api-контракт)
6. [Сервер (Go)](#6-сервер-go)
7. [Клиент (Flutter)](#7-клиент-flutter)
8. [Горячие клавиши и системный буфер на ПК](#8-горячие-клавиши-и-системный-буфер-на-пк)
9. [Структура репозитория](#9-структура-репозитория)
10. [Стратегия тестирования](#10-стратегия-тестирования)
11. [План выполнения по агентам](#11-план-выполнения-по-агентам)
12. [Definition of Done](#12-definition-of-done)
13. [Риски и открытые вопросы](#13-риски-и-открытые-вопросы)

---

## 1. Термины

| Термин | Значение |
|---|---|
| **Неймспейс** | Пара `(URL сервера, имя)`. Группа участников с общим буфером. На сервере задаётся конфигом, у клиента — любое количество, но активен ровно один (как переключение аккаунта). |
| **Устройство (device)** | Установка клиента, вошедшая в неймспейс. Имеет `device_id` (UUIDv7) и пару ключей X25519. |
| **Клип (clip)** | Одна запись буфера: текст (`text/plain; charset=utf-8`) или изображение (`image/png`, `image/jpeg`, `image/webp`, `image/gif`). |
| **Файл (лента файлов)** | Файл, которым участник поделился в неймспейсе (выбор файла, «Поделиться» на мобильных, drag&drop на ПК). Хранится на сервере зашифрованным 7 дней в отдельной ленте, не в истории клипов (§7.5). |
| **Эпоха ключа (key epoch)** | Версия симметричного ключа неймспейса `K_ns`. Меняется при отзыве устройства или смене пароля. |
| **Конверт (envelope)** | `K_ns`, зашифрованный для конкретного устройства через X25519-ECDH. |
| **«Вставить»** | Отправить содержимое локального буфера в общий (push). |
| **«Скопировать»** | Забрать последний общий клип в локальный буфер (pull). |

---

## 2. Архитектура

```
 ┌───────────── клиент (Flutter) ─────────────┐            ┌────────── сервер (Go) ──────────┐
 │  UI (app/)                                  │            │ gRPC (TLS 1.3, HTTP/2)          │
 │   ├─ экраны, навигация, темы               │            │  ├─ AuthService                 │
 │   └─ ClipboardWatcher / HotkeyService (ПК) │   gRPC     │  ├─ KeyService                  │
 │  buffer_core (чистый Dart, без Flutter)    │ ◄────────► │  ├─ ClipService, FileService    │
 │   ├─ CryptoEngine (Argon2id, X25519, AES)  │   TLS 1.3  │  └─ EventService (stream)       │
 │   ├─ AuthManager (JWT, refresh, ротация)   │            │ Auth: JWT (Ed25519) + refresh   │
 │   ├─ KeyManager (эпохи, конверты)          │            │ Store: bbolt | memory           │
 │   ├─ SyncEngine (push/pull/subscribe)      │            │ Rate limiting, лимиты размеров  │
 │   └─ NamespaceRepository                   │            │ config.json, авто-перечитывание │
 │  SecureStorage (Keychain / DPAPI / KS)     │            └─────────────────────────────────┘
 └─────────────────────────────────────────────┘
```

Принципы:

* **Сервер — слепой ретранслятор.** Хранит только шифротексты, публичные ключи, хэши токенов и
  верификаторы паролей. Компрометация сервера не раскрывает содержимое буфера и пароли.
* **Вся бизнес-логика клиента — в чистом Dart-пакете `buffer_core`**, чтобы её можно было покрыть
  `dart test` без эмулятора и переиспользовать в интеграционных тестах.
* **Контракт — только `.proto`.** Сервер и клиент разрабатываются параллельно от замороженного
  контракта и общих тест-векторов криптографии.

---

## 3. Криптография и безопасность

Полная спецификация будет лежать в `spec/crypto.md` (пишется на этапе 1 вместе с proto).
Ниже — нормативная сводка.

### 3.1 Примитивы

| Назначение | Алгоритм | Go | Dart |
|---|---|---|---|
| Растяжение пароля | Argon2id (m=64 MiB, t=3, p=1 по умолчанию; параметры приходят с сервера) | `x/crypto/argon2` | `sodium_libs` (libsodium `crypto_pwhash`) |
| Вывод ключей | HKDF-SHA-256 | `crypto/hkdf` | `cryptography` |
| Обмен ключами | X25519 | `crypto/ecdh` | `cryptography` + `cryptography_flutter` |
| Симметричное шифрование | **AES-256-GCM** (ключ 32 байта, nonce 12 байт, тег 16 байт) | `crypto/aes`, `crypto/cipher` | `cryptography` + `cryptography_flutter` |
| MAC | HMAC-SHA-256 | `crypto/hmac` | `cryptography` |
| Подпись JWT | Ed25519 (EdDSA) | `crypto/ed25519` | — (клиент токен не проверяет) |
| Подпись клипов/файлов (v1.2) | Ed25519 (RFC 8032) | `crypto/ed25519` | `cryptography` |
| Транспорт | TLS 1.3 (обязателен; самоподписанный сертификат + TOFU-пиннинг допускается) | `crypto/tls` | `grpc` + `SecurityContext` |

Go-реализация клиентской криптографии (`server/pkg/e2e`) нужна для интеграционных тестов и
генерации тест-векторов; Dart-реализация обязана давать **побайтово те же результаты**
(`testvectors/*.json`).

### 3.2 Пароль неймспейса — как он передаётся

Пароль **никогда не покидает устройство** ни в открытом виде, ни в виде, из которого можно
получить ключ шифрования.

```
salt_ns, argon_params  ←  GetNamespaceParams(namespace)        # публично, без авторизации
master      = Argon2id(password, salt_ns, argon_params)         # 32 байта, на клиенте
auth_secret = HKDF(master, info="buffer/v1/auth")               # уходит на сервер (внутри TLS)
proof_key   = HKDF(master, info="buffer/v1/device-proof")       # НЕ покидает устройство
```

* В конфиге сервера хранится строка `password_hash` в PHC-подобном формате:
  `$buffer$v1$argon2id$m=65536,t=3,p=1$<salt_ns>$<verifier>`, где
  `verifier = SHA-256(auth_secret)`. Сервер берёт из неё соль и параметры Argon2id для
  `GetNamespaceParams`, а при логине сравнивает `SHA-256(auth_secret)` с `verifier` за
  константное время.
* HKDF односторонний: зная `auth_secret` (сервер видит его при логине), нельзя получить
  `proof_key`. По `password_hash` нельзя ни войти (нужен прообраз SHA-256), ни получить ключи
  E2E. Утечка конфига даёт только офлайн-перебор, и каждая попытка стоит одного вычисления Argon2id.
* Хэш вычисляет команда `hash-password`, либо сервер сам при первом запуске, если в конфиг вписан
  открытый пароль (см. [§6.2](#62-пароли-в-конфиге)).
* Защита от онлайн-перебора: rate limit по IP (IPv6 — по /64) и по неймспейсу (по умолчанию
  5 попыток/мин); экспоненциальная задержка после неудач — только по IP, чтобы чужие ошибки не
  блокировали вход в неймспейс, ответ одинаковый для «нет неймспейса» и «неверный пароль»
  (`UNAUTHENTICATED`), для несуществующего неймспейса `GetNamespaceParams` возвращает
  детерминированную фиктивную соль (HMAC серверного секрета от имени), чтобы не раскрывать список
  неймспейсов.
* Пароль в памяти клиента живёт только до вычисления `master`; `master` не сохраняется, на диск
  (Keychain / DPAPI / Android Keystore) пишется только `proof_key`, токены и ключи устройства.

### 3.3 Ключи устройства и доказательство принадлежности

При первом входе устройство генерирует статическую пару X25519 `(dev_priv, dev_pub)` и считает

```
device_proof = HMAC(proof_key, "buffer/v1/device" ‖ ns ‖ device_id ‖ dev_pub)
```

`dev_pub` и `device_proof` регистрируются на сервере при `Login`. Сервер проверить `device_proof`
не может (нет `proof_key`) — его проверяют **другие участники**. Так сервер не может подсунуть свой
публичный ключ и встать посередине (MITM) при обмене ключами: подделать доказательство может только
тот, кто знает пароль.

Отпечаток устройства (`SHA-256(dev_pub)`, первые 10 байт в base32, `KQ7M · 4ZTD · 9HXA · B2PN`) показывается на экране
«Устройства» для визуальной сверки.

**Ключ подписи (контракт v1.2).** Кроме X25519 у устройства есть пара Ed25519 для подписи
клипов и файлов. Публичный ключ привязан к паролю так же, как `dev_pub`:
`signing_key_proof = HMAC(proof_key, "buffer/v1/signing-key" ‖ ns ‖ device_id ‖ sign_pub)`
(передаётся в `Login` или `KeyService.RegisterSigningKey`, виден в `DeviceInfo`). Общий `K_ns`
доказывает только «это написал кто-то из участников», подпись — «это написало конкретное
устройство». Подпись идёт трейлером после последнего чанка и покрывает `aad_base` и хэш всех
шифротекстов (spec/crypto.md §15). Клипы старых клиентов без подписи остаются рабочими и
помечаются как «не подтверждено подписью».

### 3.4 Ключ неймспейса и обмен через Диффи–Хеллмана

* `K_ns` — случайные 32 байта (AES-256), свой для каждой эпохи `epoch` (uint32).
* **Первое устройство** в неймспейсе (на сервере нет эпох) генерирует `K_ns`, вызывает
  `CreateEpoch(epoch=1)`. Сервер делает compare-and-set: при гонке выигрывает первый, остальные
  получают `ALREADY_EXISTS` и переходят в режим ожидания ключа.
* **Новое устройство** входит, сервер рассылает онлайн-участникам событие `KeyRequested`
  (device_id, dev_pub, device_proof). Любой онлайн-участник:
  1. проверяет `device_proof` своим `proof_key` (иначе игнорирует и показывает предупреждение);
  2. считает `shared = X25519(sender_priv, recipient_pub)`;
  3. `wrap_key = HKDF(shared, salt=random32, info="buffer/v1/envelope" ‖ ns ‖ epoch ‖ sender_id ‖ recipient_id)`;
  4. `envelope = AES-256-GCM(wrap_key, nonce, K_ns, aad = ns ‖ epoch ‖ sender_id ‖ recipient_id)`;
  5. отправляет `SubmitEnvelope`. Сервер пересылает конверт получателю (событие + хранение до
     получения).
* Получатель проверяет `device_proof` отправителя, выполняет тот же ECDH и расшифровывает `K_ns`.
* Если онлайн нет никого — устройство показывает состояние **«Ожидание ключа»** (см. дизайн) и
  получит конверт, как только кто-то из участников выйдет в сеть.
* **Ротация эпохи**: при отзыве устройства или смене пароля инициатор генерирует новый `K_ns`,
  создаёт `epoch+1` и рассылает конверты всем оставшимся устройствам. Старые клипы остаются
  зашифрованными старой эпохой; клиенты хранят ключи последних эпох (для истории).
* **Плановая ротация (v1.2)**: если у неймспейса задан `key_rotation_days` (по умолчанию 0 —
  выключено; рекомендуется 30), любой онлайн-клиент с текущим ключом ротирует его, когда эпоха
  старше периода (`EPOCH_REASON_SCHEDULED`, тот же CAS). Сервер сообщает `min_live_epoch` —
  самую старую эпоху, на которую ещё ссылаются живые клипы/файлы; ключи более старых эпох
  клиенты могут удалить, а сервер удаляет их конверты (spec/crypto.md §16).

### 3.5 Шифрование клипа

```
clip_id  = UUIDv7 (генерирует клиент)
header   = {ns, epoch, clip_id, sender_device_id, mime, plaintext_size, created_at, chunk_size}
aad_base = SHA-256(canonical_header)   # явная lp()-кодировка полей, не protobuf (spec/crypto.md §8.2)
для i-го чанка (≤ 1 MiB):
  nonce_i = nonce_prefix(8 случайных байт) ‖ uint32_be(i)
  aad_i   = aad_base ‖ uint32_be(i) ‖ is_last(1 байт)
  ct_i    = AES-256-GCM(K_ns, nonce_i, chunk_i, aad_i)
```

* Схема STREAM: переставить, обрезать или подменить чанки нельзя — расшифровка упадёт.
* `header` передаётся открыто (серверу нужны размер/тип для лимитов и превью-метаданных), но
  аутентифицирован через AAD. Сам тип (`text`/`image`) раскрывается серверу — осознанный
  компромисс ради UX (иконка в истории без расшифровки не нужна, можно скрыть — см. §13).
* Лимиты: текст ≤ 1 MiB, изображение ≤ `limits.max_clip_bytes` (по умолчанию 20 MiB).
  Изображения перед отправкой не пережимаются; PNG — формат по умолчанию при чтении из буфера.
* Клиент дедуплицирует: хэш последнего отправленного/полученного содержимого, чтобы не зациклить
  автоотправку (см. §8).

**Контракт v1.2** (CONTRACT.md §12–§13) добавляет к клипам:
* **Закреплённые клипы** — `PinClip`; не вытесняются `history_size` и не удаляются по TTL
  (не более `limits.max_pinned`, по умолчанию 50). Состояние хранит сервер, в AAD не входит.
* **Чувствительные (самоуничтожающиеся) клипы** — `sensitive_ttl_seconds` (10 с … 24 ч) в
  заголовке; при ненулевом значении он дописывается в канонический заголовок
  (`lp("sensitive") ‖ u32(ttl)`), т.е. аутентифицирован. Сервер удаляет клип по истечении,
  получатели помечают буфер как чувствительный и очищают его.
* **Скрытые метаданные** — `CLIP_KIND_OPAQUE` (`application/octet-stream`): настоящие тип и MIME
  лежат внутри шифротекста, содержимое дополнено по схеме Padmé (минимум 256 байт). Включается
  на неймспейс опцией `hide_metadata`.
* **Форматированный текст** — MIME `text/html; charset=utf-8` и `text/markdown; charset=utf-8`
  у текстовых клипов; клиент показывает исходник или рендер по переключателю.
* **Подписи** Ed25519 (§3.3).
Всё это не меняет байты старых клипов, существующие неймспейсы работают как раньше. Все клиенты
поддерживают форматированный текст и секреты: на сервере v1.2 они отправляются как есть, без
понижения до обычного текста.

### 3.6 Модель угроз (кратко)

| Угроза | Защита |
|---|---|
| Прослушка сети | TLS 1.3 + E2E AES-256-GCM |
| Скомпрометированный сервер читает буфер | E2E: у сервера нет `K_ns` |
| Сервер подменяет ключ устройства (MITM при DH) | `device_proof` на `proof_key`, которого нет у сервера |
| Утечка конфига сервера | Только соль + SHA-256(auth_secret) → перебор с Argon2id |
| Кража refresh-токена | Ротация + детектирование повторного использования (отзыв всей семьи) |
| Украденное устройство | Отзыв устройства → ротация эпохи **и смена пароля**: у украденного устройства остаётся `proof_key`, и без смены пароля скомпрометированный сервер может снова выдать его за участника |
| Сервер навязывает дешёвый Argon2id | Клиент требует `m ≥ 19456, t ≥ 2` и закрепляет соль и параметры после первого входа |
| Подмена сертификата (TOFU / `#fp=`) | Пин сверяется с листовым сертификатом после рукопожатия; несовпадающий лист принимается только если вся цепочка валидна по системным корневым сертификатам для DNS-имени сервера (переход на Let's Encrypt), после чего пин снимается |
| Перебор пароля онлайн | Rate limit, задержки, единый ответ об ошибке |
| Подмена/переупорядочивание чанков | AEAD + индекс чанка и флаг конца в AAD |

---

## 4. Авторизация: JWT + refresh

* **Access token** — JWT, `alg=EdDSA`, TTL 15 мин. Claims: `iss`, `sub=device_id`, `ns`,
  `pwv` (версия пароля: первые 8 байт `SHA-256(password_hash)`), `iat`, `exp`, `jti`. Передаётся в metadata
  `authorization: Bearer …`, проверяется gRPC-интерсептором (unary + stream).
* **Refresh token** — непрозрачные 32 случайных байта (base64url), TTL 30 дней, sliding.
  На сервере хранится только `SHA-256(token)`, `family_id`, `device_id`, `expires_at`.
* **Ротация**: каждый `Refresh` выдаёт новую пару и помечает старый refresh использованным.
  Повторное предъявление использованного токена ⇒ отзыв всей семьи (признак кражи) ⇒ клиент
  показывает «Сессия завершена, войдите снова».
* **Долгоживущие стримы** (`EventService.Subscribe`): токен проверяется при открытии; сервер
  закрывает стрим с `UNAUTHENTICATED` по истечении `exp`, клиент прозрачно делает refresh и
  переподключается.
* **Смена пароля** в конфиге ⇒ меняется `pwv` неймспейса ⇒ все access/refresh с прежним `pwv`
  недействительны ⇒ сервер рассылает `SessionInvalidated`, клиенты просят пароль заново.
  Счётчик поколений вручную вести не нужно: версия выводится из самого хэша.
* **Logout** отзывает семью refresh-токенов устройства; «Удалить неймспейс» на клиенте = logout +
  удаление ключей из secure storage.
* Хранение на клиенте: `flutter_secure_storage` (Keychain на macOS/iOS, DPAPI на Windows,
  Keystore на Android, libsecret на Linux). Refresh выполняется одним «singleflight» —
  параллельные запросы ждут один обновлённый токен.

---

## 5. gRPC API (контракт)

Пакет `buffer.v1`, файлы в `proto/buffer/v1/`. Генерация через **buf** (`buf generate`):
Go — `protoc-gen-go` + `protoc-gen-go-grpc`; Dart — `protoc_plugin`. Линтер `buf lint`,
контроль совместимости `buf breaking`.

```proto
// common.proto
message NamespaceRef { string name = 1; }
message Argon2Params { uint32 memory_kib = 1; uint32 iterations = 2; uint32 parallelism = 3; }
enum ClipKind { CLIP_KIND_UNSPECIFIED = 0; CLIP_KIND_TEXT = 1; CLIP_KIND_IMAGE = 2; }
message DeviceInfo {
  string device_id = 1; string display_name = 2; Platform platform = 3;
  bytes public_key = 4; bytes device_proof = 5;
  google.protobuf.Timestamp registered_at = 6; google.protobuf.Timestamp last_seen_at = 7;
  bool online = 8;
}

// auth.proto
service AuthService {
  rpc GetNamespaceParams(GetNamespaceParamsRequest) returns (GetNamespaceParamsResponse); // без auth
  rpc Login(LoginRequest) returns (LoginResponse);                                         // без auth
  rpc Refresh(RefreshRequest) returns (RefreshResponse);                                   // без auth
  rpc Logout(LogoutRequest) returns (LogoutResponse);
}
message GetNamespaceParamsResponse { bytes salt = 1; Argon2Params argon2 = 2; uint32 protocol_version = 3; }
message LoginRequest {
  string namespace = 1; bytes auth_secret = 2;
  string device_id = 3;            // пусто при первом входе → сервер выдаст
  string display_name = 4; Platform platform = 5;
  bytes public_key = 6; bytes device_proof = 7;
}
message LoginResponse {
  TokenPair tokens = 1; string device_id = 2; uint32 current_epoch = 3; // 0 = эпох нет
  repeated DeviceInfo devices = 4; ServerLimits limits = 5;
}
message TokenPair { string access_token = 1; google.protobuf.Timestamp access_expires_at = 2;
                    string refresh_token = 3; google.protobuf.Timestamp refresh_expires_at = 4; }

// keys.proto
service KeyService {
  rpc ListDevices(ListDevicesRequest) returns (ListDevicesResponse);
  rpc CreateEpoch(CreateEpochRequest) returns (CreateEpochResponse);     // CAS по номеру эпохи
  rpc SubmitEnvelopes(SubmitEnvelopesRequest) returns (SubmitEnvelopesResponse);
  rpc GetEnvelopes(GetEnvelopesRequest) returns (GetEnvelopesResponse);  // мои конверты
  rpc RevokeDevice(RevokeDeviceRequest) returns (RevokeDeviceResponse);
  rpc RenameDevice(RenameDeviceRequest) returns (RenameDeviceResponse);
}
message KeyEnvelope {
  uint32 epoch = 1; string sender_device_id = 2; string recipient_device_id = 3;
  bytes hkdf_salt = 4; bytes nonce = 5; bytes ciphertext = 6;
}

// clips.proto
service ClipService {
  rpc Push(stream PushRequest) returns (PushResponse);          // 1-й msg — header, далее чанки
  rpc Fetch(FetchRequest) returns (stream FetchResponse);       // clip_id пуст → последний
  rpc ListHistory(ListHistoryRequest) returns (ListHistoryResponse); // только метаданные
  rpc DeleteClip(DeleteClipRequest) returns (DeleteClipResponse);
}
message ClipHeader {
  string clip_id = 1; uint32 epoch = 2; string sender_device_id = 3; ClipKind kind = 4;
  string mime = 5; uint64 plaintext_size = 6; uint32 chunk_size = 7; uint32 chunk_count = 8;
  bytes nonce_prefix = 9; google.protobuf.Timestamp created_at = 10;
}
message EncryptedChunk { uint32 index = 1; bool is_last = 2; bytes ciphertext = 3; }
message PushRequest { oneof msg { ClipHeader header = 1; EncryptedChunk chunk = 2; } }
message FetchResponse { oneof msg { ClipHeader header = 1; EncryptedChunk chunk = 2; } }

// events.proto
service EventService {
  rpc Subscribe(SubscribeRequest) returns (stream Event);  // сервер шлёт Heartbeat каждые 20 с
}
message Event {
  uint64 seq = 1; google.protobuf.Timestamp at = 2;
  oneof payload {
    ClipAdded clip_added = 10;          // ClipHeader, без данных
    ClipDeleted clip_deleted = 11;
    DeviceJoined device_joined = 12;
    DeviceRevoked device_revoked = 13;  // если это я — клиент стирает ключи
    KeyRequested key_requested = 14;    // новое устройство ждёт K_ns
    EnvelopeAvailable envelope_available = 15;
    EpochRotated epoch_rotated = 16;
    PresenceChanged presence_changed = 17;
    Heartbeat heartbeat = 18;
    SessionInvalidated session_invalidated = 19; // смена пароля/отзыв
  }
}
message SubscribeRequest { uint64 resume_after_seq = 1; }  // догоняем пропущенные события

// files.proto (контракт v1.1, §7.5)
service FileService {
  rpc Upload(stream UploadRequest) returns (UploadResponse);          // header, затем чанки
  rpc ListFiles(ListFilesRequest) returns (ListFilesResponse);        // новые сверху, страницы
  rpc Download(DownloadRequest) returns (stream DownloadResponse);    // from_chunk — докачка
  rpc DeleteFile(DeleteFileRequest) returns (DeleteFileResponse);
  rpc GetUploadStatus(GetUploadStatusRequest) returns (GetUploadStatusResponse); // v1.2: докачка загрузки
}

// контракт v1.2 (CONTRACT.md §12–§13), всё аддитивно:
//   ClipService.PinClip; KeyService.RegisterSigningKey, KeyService.ListEpochs;
//   ClipKind.CLIP_KIND_OPAQUE; ClipHeader.sensitive_ttl_seconds; ContentSignature-трейлер
//   в Push/Fetch/Upload/Download; UploadRequest.resume; NamespaceOptions{hide_metadata,
//   key_rotation_days}; события ClipPinned, MinLiveEpochChanged, NamespaceSettingsChanged;
//   contract_revision = 2 в GetNamespaceParams/Login.

// telemetry.proto (необязательный сервис, сервер ≥ 1.6.0, CONTRACT.md §15)
service TelemetryService {
  rpc Report(ReportRequest) returns (ReportResponse);  // метрики клиента и отчёты об ошибках
}
```

Коды ошибок: `UNAUTHENTICATED` (токен/пароль), `PERMISSION_DENIED` (чужой неймспейс, отозванное
устройство), `RESOURCE_EXHAUSTED` (rate limit, размер клипа — в `ErrorInfo.reason`),
`FAILED_PRECONDITION` (устаревшая эпоха, `ALREADY_EXISTS` при гонке эпох), `NOT_FOUND`.
Детали — через `google.rpc.ErrorInfo` с `reason` из фиксированного enum-списка в
`proto/buffer/v1/errors.proto`, чтобы клиент мог локализовать сообщения.

---

## 6. Сервер (Go)

### 6.1 Развёртывание: один JSON + `docker compose up`

Всё, что нужно оператору:

```bash
git clone <repo> buffer && cd buffer
cp config/config.example.json config/config.json   # вписать неймспейсы и пароли (§6.2)
docker compose up -d
docker compose logs buffer                          # отпечаток сертификата и ссылки для подключения
```

**Минимальный `config/config.json`** — только список неймспейсов, всё остальное имеет значения
по умолчанию:

```json
{
  "$schema": "./config.schema.json",
  "namespaces": [
    { "name": "family", "password_hash": "$buffer$v1$argon2id$m=65536,t=3,p=1$q2Vx…$Zk9y…" },
    { "name": "work",   "password": "coral-tiger-lamp-orbit-velvet" }
  ]
}
```

`config.schema.json` (JSON Schema) лежит рядом и даёт автодополнение и проверку в VS Code и
JetBrains. Сервер читает конфиг строго: неизвестное поле, дубликат имени или отсутствие пароля —
это ошибка запуска с понятным сообщением и позицией в файле, например:
`config.json:7:5: namespaces[1] "work": укажите ровно одно из "password" или "password_hash"`.

**Необязательные поля** (JSON не поддерживает длительности, поэтому единицы измерения указаны в имени поля):

| Поле | По умолчанию | Назначение |
|---|---|---|
| `listen` | `":7443"` | адрес gRPC внутри контейнера |
| `public_address` | — | `host:port`, по которому клиенты видят сервер; нужен для ссылок подключения в логах |
| `tls.mode` | `"self-signed"` | `self-signed` — сервер сам выпускает сертификат, клиенты закрепляют его отпечаток (TOFU); `acme` — Let's Encrypt (нужны `tls.domain`, `tls.email` и порт 443; отпечаток не печатается, ссылки без `#fp=`, клиенты проверяют сертификат обычной цепочкой CA и именем хоста, поэтому продление с новым ключом ничего не ломает); `files` — свои `tls.cert_file`/`tls.key_file`. Переход с `self-signed` на `acme`: устройство с закреплённым старым отпечатком, получив другой, но валидный по системным корневым сертификатам и имени хоста сертификат, сам снимает пин и переходит в режим CA (только если сервер добавлен по DNS-имени, не по IP/`localhost`); в остальных случаях — «Сертификат сервера изменился», как раньше |
| `limits.max_clip_mb` | `20` | максимальный размер изображения |
| `limits.max_text_kb` | `1024` | максимальный размер текста |
| `limits.history_size` | `20` | сколько последних клипов хранить на неймспейс (`1` — только последний) |
| `limits.clip_ttl_hours` | `168` | клипы старше удаляются |
| `limits.max_file_mb` | `100` | максимальный размер одного файла в ленте файлов (§7.5) |
| `limits.file_ttl_hours` | `168` | файлы старше удаляются (7 дней) |
| `limits.files_quota_mb` | `2048` | суммарный объём файлов на неймспейс; сверх квоты загрузка отклоняется, старые файлы автоматически не вытесняются |
| `limits.max_pinned` | `50` | (v1.2) сколько клипов можно закрепить в неймспейсе; закреплённые не вытесняются `history_size` и не удаляются по TTL; `0` — закрепление выключено |
| `limits.upload_resume_hours` | `24` | (v1.2) сколько хранить прерванную загрузку файла для докачки; до завершения она занимает квоту; `0` — докачки нет |
| `limits.login_attempts_per_minute` | `5` | rate limit входа на IP и на неймспейс |
| `limits.max_devices_per_namespace` | `50` | |
| `tokens.access_ttl_minutes` / `tokens.refresh_ttl_days` | `15` / `30` | время жизни JWT и refresh-токена |
| `log.level` | `"info"` | `debug` \| `info` \| `warn` \| `error` |
| `file_storage.large_files_dir` | — | абсолютный путь **внутри контейнера** для больших файлов (например, HDD, смонтированный в `/bulk`); каталог должен существовать, иначе сервер не стартует. Не задан — все файлы в `/data/files`. Изменение — только после перезапуска |
| `file_storage.large_file_threshold_mb` | `200` | файлы с размером больше порога идут в `large_files_dir`; применяется на лету |
| `file_storage.min_free_disk_mb` | `2048` | сколько места оставлять свободным на каждом диске хранения; загрузка, которая съела бы этот запас, отклоняется с `STORAGE_FULL`; применяется на лету |
| `file_storage.s3` | — | (необязательно) S3/MinIO как ещё один уровень хранения файлов, см. «S3 / MinIO» ниже. Изменение — только после перезапуска |
| `file_storage.s3.endpoint` | обязательно | `host:port` или `http(s)://host:port` без пути; в docker compose — имя сервиса: `http://minio:9000` |
| `file_storage.s3.bucket` | обязательно | бакет; если его нет, сервер создаёт его при старте |
| `file_storage.s3.region` | `"us-east-1"` | регион для подписи SigV4 (у MinIO по умолчанию `us-east-1`); задан явно — запроса GetBucketLocation нет |
| `file_storage.s3.use_ssl` | по схеме `endpoint`, иначе `true` | TLS до S3; должно совпадать со схемой, если она указана |
| `file_storage.s3.path_style` | `true` | адресация `host/bucket/key`; `false` — virtual-host (`bucket.host`), нужна только некоторым облачным S3 |
| `file_storage.s3.prefix` | `""` | префикс ключей объектов (`<prefix><ns>/<id>`), чтобы делить бакет с другими сервисами |
| `file_storage.s3.applies_to` | `"all"` | `all` — все новые файлы в S3; `large` — только файлы больше `large_file_threshold_mb` (вместо `large_files_dir`) |
| `file_storage.s3.access_key` / `secret_key` | — | ключи; вместо них можно `access_key_file` / `secret_key_file` (абсолютный путь, например docker secret) или переменные окружения `BUFFER_S3_ACCESS_KEY` / `BUFFER_S3_SECRET_KEY` |
| `file_storage.s3.staging_dir` | `/data/files/.s3` | локальный каталог для незавершённых и прерванных (докачиваемых) загрузок, пока файл не загружен в S3 целиком |
| `metrics.listen` | `""` | адрес HTTP-listener мониторинга внутри контейнера (например, `"0.0.0.0:9464"`): `/healthz`, `/readyz`, `/metrics` (§6.5); пусто — выключен. Изменения `metrics.*` — только после перезапуска |
| `metrics.token` / `metrics.token_file` | — | bearer-токен (≥ 16 символов) для `/metrics`; `token_file` — абсолютный путь к файлу с токеном; задаётся одно из двух |
| `metrics.namespace_labels` | `true` | метка `namespace` у метрик по неймспейсам; `false` — только суммы, имена неймспейсов в `/metrics` не попадают |
| `telemetry.enabled` | `true` | принимать телеметрию клиентов (§6.5, «Телеметрия клиентов»); `false` — клиенты получают ответ «выключено» и перестают отправлять, ничего не записывается. Применяется на лету |
| `telemetry.loki_url` | `""` | базовый URL Loki для отчётов об ошибках клиентов, в профиле `monitoring` — `"http://loki:3100"`; пусто — отчёты пишутся в лог сервера. Изменение — только после перезапуска |
| `telemetry.loki_tenant` | — | (необязательно) tenant Loki (`X-Scope-OrgID`) для многопользовательских установок Loki. Изменение — только после перезапуска |
| `cache.redis` | — | (необязательно) горячий кэш шифротекстов свежих клипов и небольших файлов в Redis, см. §6.6; нет объекта — кэша нет. Изменения `cache.*` — только после перезапуска |
| `cache.redis.addr` | обязательно | `host:port`; в docker compose (профиль `redis`) — `"redis:6379"` |
| `cache.redis.password_file` | — | абсолютный путь к файлу с паролем Redis, например `"/config/redis.password"`; нет — без AUTH |
| `cache.redis.db` | `0` | номер базы Redis (0–255) |
| `cache.redis.clip_ttl` / `file_ttl` | `"24h"` / `"24h"` | сколько максимум держать клип / файл в кэше (длительность Go: `"30m"`, `"24h"`; от 1 мин до 720 ч); собственный срок элемента (`clip_ttl_hours`, `sensitive_ttl_seconds`, `file_ttl_hours`) не превышается никогда |
| `cache.redis.max_clip_bytes` / `max_file_bytes` | `1048576` / `1048576` | клипы и файлы с бо́льшим шифротекстом не кэшируются; `0` — этот вид не кэшировать |
| `cache.redis.op_timeout` | `"50ms"` | предел на любую операцию с Redis: на столько максимум кэш может задержать запрос (от 1 мс до 5 с) |
| `namespaces[].name` | обязательно | `^[a-z0-9][a-z0-9._-]{0,62}$` |
| `namespaces[].password_hash` / `password` | обязательно ровно одно | см. §6.2 |
| `namespaces[].argon2` | `{"memory_kib":65536,"iterations":3,"parallelism":1}` | только вместе с `password`; в `password_hash` параметры уже внутри |
| `namespaces[].limits` | — (наследуются глобальные) | (v1.2) переопределение любых ключей `limits`, кроме `login_attempts_per_minute`, для одного неймспейса |
| `namespaces[].hide_metadata` | `false` | (v1.2) клиенты обязаны отправлять «непрозрачные» клипы: тип и MIME скрыты внутри шифрования, размер округлён (Padmé). Клиенты ≤ 1.3 такие клипы не прочитают — включать, когда все устройства обновлены |
| `namespaces[].key_rotation_days` | `0` | (v1.2) плановая ротация ключа неймспейса раз в N дней (рекомендуется `30`); `0` — выключено |

Пример переопределений на неймспейс (v1.2): у `family` — большие файлы и ротация ключа раз в
30 дней, у `work` — маленькая квота и скрытые метаданные; неймспейсы без этих полей работают
как раньше.

```json
{
  "limits": { "files_quota_mb": 2048, "max_pinned": 50, "upload_resume_hours": 24 },
  "namespaces": [
    { "name": "family", "password_hash": "…", "key_rotation_days": 30,
      "limits": { "files_quota_mb": 10240, "max_file_mb": 4096 } },
    { "name": "work", "password_hash": "…", "hide_metadata": true,
      "limits": { "files_quota_mb": 1024, "history_size": 50 } }
  ]
}
```

**Что сервер создаёт сам** при первом запуске в томе `/data` (переживает пересоздание контейнера):
ключ подписи JWT (Ed25519), серверный секрет для фиктивных солей (§3.2), самоподписанный
TLS-сертификат и базу bbolt. Бэкап сервера — это бэкап тома `buffer-data` и `config/config.json`.
Если потерять `/data`, клиенты увидят «Сертификат сервера изменился», и всем придётся войти заново.

Клиенты проверяют самоподписанный сертификат только по закреплённому отпечатку SHA-256
(имя хоста и CA не проверяются), поэтому IP, внутренний DNS или проброс портов работают без
настройки SAN.

**Лог при старте** — всё, что нужно раздать участникам (кроме пароля):

```
Buffer server 1.0.0 · слушаю :7443 · TLS self-signed
Отпечаток сертификата SHA-256:
  A1F3 9C0E 77B2 D41A 5E60 C3B8 0F2D 91AA 4C7E 2B19 E8D0 36F5 AB02 7C4D 11E9 F0B6
Неймспейсы: family (3 устройства), work (0)
Ссылки для подключения (пароль в них НЕ входит):
  buffer://clip.home.lan:7443/family#fp=A1F39C0E77B2D41A5E60C3B80F2D91AA4C7E2B19E8D036F5AB027C4D11E9F0B6
  buffer://clip.home.lan:7443/work#fp=A1F39C0E…
```

Ссылку можно вставить в поле «Адрес сервера» на экране добавления неймспейса (S02): клиент сам
заполнит адрес и имя и закрепит отпечаток без диалога TOFU (S03).

**`docker-compose.yml`** (в корне репозитория; сокращённо — без профиля `minio`, см. «S3 / MinIO» ниже):

```yaml
services:
  buffer:
    build: ./server
    image: buffer-server:local        # после релиза: ghcr.io/<owner>/buffer-server:1
    restart: unless-stopped
    ports:
      - "7443:7443"
      # - "127.0.0.1:9464:9464"       # необязательно: мониторинг только на loopback хоста (§6.5)
    volumes:
      - ./config:/config              # монтируется КАТАЛОГ, а не файл (см. ниже)
      - buffer-data:/data             # ключи, сертификат, база
      # - /mnt/hdd/buffer-files:/bulk # необязательно: большие файлы на HDD (см. ниже)
    read_only: true
    cap_drop: [ALL]
    cap_add: [CHOWN, DAC_OVERRIDE, FOWNER]   # только чтобы переписать config.json с сохранением владельца
    security_opt: ["no-new-privileges:true"]
    healthcheck:
      test: ["CMD", "/buffer-server", "healthcheck"]
      interval: 30s
      timeout: 3s
      retries: 3

volumes:
  buffer-data:
```

* Образ: многоэтапная сборка `golang:1.26-alpine` → `gcr.io/distroless/static-debian12`,
  `CGO_ENABLED=0`, `ENTRYPOINT ["/buffer-server"]`, `CMD ["serve","--config","/config/config.json"]`.
  Первый `docker compose up` собирает образ (~1 мин). После этапа 4 появится готовый образ в GHCR.
* Монтируется каталог `./config`, а не файл: редакторы сохраняют файл через rename, и при
  монтировании одного файла контейнер продолжал бы видеть старую версию. Кроме того, атомарная
  перезапись при автохэшировании пароля (§6.2) требует доступа к каталогу.
* **Изменения конфига применяются без перезапуска**: сервер следит за каталогом
  (fsnotify + опрос раз в 10 с как запасной вариант). Добавленные и удалённые неймспейсы, новые
  пароли и лимиты применяются на лету. Невалидный конфиг отклоняется с ошибкой в логе, и сервер
  продолжает работать со старым. `docker compose restart` тоже подходит: клиенты
  переподключаются сами.
* Удалённый из конфига неймспейс: активные стримы закрываются, данные удаляются по `clip_ttl_hours`.
* Если `config/config.json` нет, сервер завершается с подсказкой скопировать `config.example.json`.

**Большие файлы на отдельном диске (SSD + HDD).** Именованный том `buffer-data` Docker хранит в
`/var/lib/docker/volumes/…`, то есть на **корневом диске** хоста (обычно небольшой SSD, общий с
другими сервисами). Чтобы файлы до 4 ГБ не забивали его, большие файлы можно класть на
отдельный диск: смонтировать каталог HDD в контейнер (bind mount) и указать его в конфиге.

1. Создать каталог на HDD **заранее** (bind mount не создаёт его сам, а сервер откажется
   стартовать без него — чтобы при не примонтированном диске файлы не легли молча на корневой):
   `sudo mkdir -p /mnt/hdd/buffer-files && sudo chmod 700 /mnt/hdd/buffer-files`
   (контейнер работает от root, отдельный `chown` не нужен).
2. В `docker-compose.yml` раскомментировать строку тома `- /mnt/hdd/buffer-files:/bulk`.
3. В `config/config.json`:

```json
{
  "limits": { "max_file_mb": 4096, "files_quota_mb": 20480 },
  "file_storage": {
    "large_files_dir": "/bulk",
    "large_file_threshold_mb": 200,
    "min_free_disk_mb": 2048
  },
  "namespaces": [ … ]
}
```

4. `docker compose up -d` (смена `large_files_dir` требует перезапуска; порог и запас места
   применяются на лету).

Файлы ≤ 200 МБ остаются в `/data/files` (SSD), более крупные пишутся в `/bulk/<ns>/<id>`;
временный файл загрузки создаётся на том же диске (`/bulk/.tmp`), поэтому публикация остаётся
атомарной. Уже загруженные файлы продолжают работать: сервер ищет файл на обоих дисках, а при
старте чистит незавершённые загрузки и «осиротевшие» файлы на обоих. Перед приёмом загрузки
(после проверки квоты) сервер проверяет место на выбранном диске: свободно должно быть не
меньше размера файла + `min_free_disk_mb` + ещё не дописанные части идущих загрузок на этот
диск; иначе — `RESOURCE_EXHAUSTED / STORAGE_FULL`. Если диск всё же заполнится во время
загрузки (ENOSPC), загрузка прерывается с той же ошибкой, временный файл удаляется. Клипы
по-прежнему хранятся в базе в `/data`. Бэкап теперь включает и каталог HDD. При квоте 20 ГБ
на неймспейс HDD на 100 ГБ хватит на ~4 заполненных неймспейса с учётом запаса.

**S3 / MinIO.** Файлы можно хранить в S3-совместимом хранилище (MinIO, AWS S3, …) —
это дополнительный уровень рядом с `/data/files` и `large_files_dir`, логика ленты файлов не
меняется: квота, TTL, `STORAGE_FULL`, докачка загрузки (§13.8 контракта) и скачивания с
`from_chunk` работают так же. Загрузка сначала пишется на локальный диск (`staging_dir`, по
умолчанию `/data/files/.s3`, там же живут прерванные загрузки до докачки — они переживают
перезапуск), и только после последнего чанка файл целиком загружается в бакет (один PUT или
multipart по 16 МБ; существующий объект никогда не перезаписывается). Поэтому на диске сервера
нужно место под одновременные загрузки, а проверка свободного места (`min_free_disk_mb`)
относится к диску `staging_dir`. Скачивание — ranged GET прямо из бакета. Уже лежащие на дисках
файлы остаются доступны.

MinIO в том же `docker compose` — профиль `minio` (сервис `minio` без опубликованных портов,
общая с `buffer` внутренняя сеть `storage`):

```bash
echo "MINIO_ROOT_PASSWORD=$(openssl rand -hex 16)" >> .env    # MINIO_ROOT_USER по умолчанию buffer
docker compose --profile minio up -d
```

```json
{
  "file_storage": {
    "s3": { "endpoint": "http://minio:9000", "bucket": "buffer", "applies_to": "all" }
  },
  "namespaces": [ … ]
}
```

Ключи в этом случае берутся из окружения контейнера (`BUFFER_S3_ACCESS_KEY` /
`BUFFER_S3_SECRET_KEY`, в `docker-compose.yml` по умолчанию равны `MINIO_ROOT_USER` /
`MINIO_ROOT_PASSWORD`); для продакшена лучше завести отдельного пользователя MinIO с правами
`s3:ListBucket`, `s3:GetObject`, `s3:PutObject`, `s3:DeleteObject` на бакет. Образ MinIO задаётся
переменной `MINIO_IMAGE` (официальные образы `minio/minio` больше не публикуются, по умолчанию —
поддерживаемая сборка сообщества). Веб-консоль наружу не открыта; при необходимости добавьте
сервису `minio` `ports: ["127.0.0.1:9001:9001"]`.

Почему MinIO «работал по внешнему адресу, но не по docker-сети» и как это устроено здесь:

* **Адресация бакета.** Virtual-host-стиль превращает `http://minio:9000` в `buffer.minio`, а такого
  имени в docker DNS нет. Buffer по умолчанию использует path-style (`path_style: true`).
* **Регион.** Без явного региона клиент делает GetBucketLocation и может подписать запрос не тем
  регионом; здесь регион всегда задан (`us-east-1` по умолчанию).
* **Подпись SigV4 и Host.** Подпись включает заголовок `Host`; обратный прокси перед MinIO, который
  меняет Host, даёт `SignatureDoesNotMatch`. Внутри docker ходите напрямую на `http://minio:9000`.
* **TLS.** Внутри docker-сети MinIO обычно слушает plain HTTP: `http://` в `endpoint` (или
  `use_ssl: false`). Несовпадение схемы распознаётся и объясняется.

При старте сервер проверяет подключение (создаёт бакет, если его нет, пишет, читает и удаляет
пробный объект) и при ошибке не запускается, а пишет причину и подсказку, например:
`s3: listing bucket buffer at http://minio:9000: … no such host` + `hint: cannot resolve "minio".
Inside docker compose use the service name … and make sure buffer and minio share a network`.
Подсказки есть для DNS, отказа в соединении, таймаута, HTTP/HTTPS, сертификата, неверных ключей,
несовпадения подписи или региона и нехватки прав. Смоук-тест `integration/docker/smoke_minio.sh`
(в CI) поднимает профиль `minio` и проверяет загрузку, докачку и чтение через docker-сеть.

### 6.2 Пароли в конфиге

Пароль неймспейса — это не только вход на сервер: из него выводится `proof_key`, которым
участники подтверждают ключи устройств (§3.3). **Кто знает пароль, тот полноправный участник
неймспейса.** Поэтому в конфиге пароль не должен храниться открытым текстом дольше необходимого.

**Способ 1 — рекомендуемый: вписать хэш.**

```bash
docker compose run --rm buffer hash-password
```

Команда дважды спрашивает пароль без эха: он не попадает ни в историю shell, ни в переменные
окружения, ни в логи. Затем она печатает строку `$buffer$v1$argon2id$…`, которую нужно вставить в
`"password_hash"`. Дополнительно:

* `hash-password --generate` генерирует стойкую парольную фразу (6 слов, ≈ 77 бит), печатает её
  один раз вместе с хэшем;
* оценивает стойкость введённого пароля и предупреждает, если он слабый (< 12 символов или
  словарный). Для хэша это критично: утёкший конфиг можно перебирать офлайн.

По хэшу нельзя войти в неймспейс и нельзя получить ключи шифрования (§3.2), поэтому конфиг с
хэшами можно хранить в бэкапах, и его утечка не критична, если пароль стойкий.

**Способ 2 — быстрый: открытый пароль с автозаменой.**
Слабый открытый пароль (в том числе значение из `config.example.json`) — ошибка конфига, сервер
не запустится; отключить проверку для неймспейса можно полем `"allow_weak_password": true`.
Можно вписать `"password": "…"` и запустить `docker compose up`. При старте сервер:

1. генерирует соль и вычисляет `password_hash` (то же, что делает `hash-password`);
2. **атомарно переписывает `config.json`**: заменяет `password` на `password_hash`, сохраняет
   владельца и права файла, остальные поля и их порядок не трогает;
3. пишет в лог: `namespace "work": пароль захэширован, открытый текст удалён из config.json`.

Если файл недоступен для записи, сервер всё равно запускается, но пишет в лог предупреждение и
готовую строку `password_hash` для ручной замены. Ограничение способа: пароль какое-то время лежал
на диске открытым текстом и мог остаться в резервных копиях редактора (`config.json~`, `.swp`), в
истории git или в неперезаписанных блоках диска. Для домашнего сервера это приемлемо; для
важных неймспейсов используйте способ 1.

**Чего не делать:**

* Не передавать пароли через `environment:` в compose и через `-e`: они видны в
  `docker inspect`, `/proc/<pid>/environ` и логах CI.
* Не коммитить `config/config.json`. Он есть в `.gitignore`, в репозитории лежит только
  `config.example.json`.
* Не отправлять пароль тем же каналом, что и ссылку подключения. Ссылка из лога безопасна для
  передачи (в ней только адрес, имя и отпечаток), пароль лучше передать через менеджер паролей
  или лично.

**Смена пароля**: заменить `password_hash` (или вписать новый `password`) и сохранить файл.
Сервер подхватит изменение, отзовёт все сессии неймспейса (`SessionInvalidated`), и устройства
попросят новый пароль (экран S13). **Отзыв неймспейса**: удалить его из списка.

### 6.3 Команды бинарника

```bash
buffer-server serve --config /config/config.json   # по умолчанию в контейнере
buffer-server hash-password [--generate]           # хэш для "password_hash"
buffer-server check-config --config …              # проверить конфиг, не запуская сервер
buffer-server healthcheck                          # для healthcheck в compose (gRPC health)
buffer-server fingerprint                          # SHA-256 TLS-сертификата для сверки TOFU
buffer-server version
```

Все команды доступны через `docker compose run --rm buffer <команда>`.

### 6.4 Пакеты

```
server/
  Dockerfile
  cmd/buffer-server/        main, команды (cobra)
  internal/config/          строгий JSON-парсер, defaults, валидация с позициями,
                            автохэширование и атомарная перезапись, watcher
  internal/bootstrap/       первичная генерация ключа JWT, серверного секрета, TLS-сертификата
  internal/passhash/        формат $buffer$v1$…, Argon2id → HKDF → verifier, оценка стойкости
  internal/auth/            проверка верификатора, фиктивная соль, rate limiter, логин
  internal/token/           JWT (Ed25519) выпуск/проверка, refresh-семьи, ротация
  internal/store/           интерфейсы Store + bolt/ и memory/ реализации
  internal/blobstore/       blob-хранилище файлов (интерфейс + ФС: files/<ns>/<file_id>)
  internal/hub/             pub/sub событий по неймспейсу, presence, seq, буфер для resume
  internal/service/         реализации AuthService, KeyService, ClipService, EventService,
                            FileService
  internal/grpcserver/      сборка сервера, TLS (self-signed/acme/files), интерсепторы,
                            gRPC health
  internal/transport/       транспортные настройки gRPC (окна, лимиты, keepalive) — общие
                            для сервера, тестов и бенчмарков
  internal/cache/           необязательный горячий кэш шифротекстов в Redis (§6.6)
  internal/metrics/         Prometheus-метрики, интерсепторы метрик, /healthz, /readyz (§6.5)
  pkg/e2e/                  эталонная клиентская криптография (Go) для тестов и векторов
  pkg/testclient/           Go-клиент для интеграционных тестов
```

* Логи: `log/slog` в человекочитаемом формате (`log.format: "json"` — опционально).
  **Никогда** не логируются пароли, `auth_secret`, токены и шифротексты.
* Graceful shutdown по SIGTERM (`docker compose down`): стримы закрываются с `UNAVAILABLE`,
  сервер дожидается завершения начатых Push.
* Кроме Docker-образа, `goreleaser` собирает бинарники под linux/amd64, linux/arm64, darwin и
  windows для запуска без Docker.

### 6.5 Мониторинг: `/healthz`, `/readyz`, Prometheus

По умолчанию выключен. Включается отдельным HTTP-listener (без TLS — только для локальной сети
хоста):

```json
{
  "metrics": { "listen": "0.0.0.0:9464", "token_file": "/config/metrics.token" },
  "namespaces": [ … ]
}
```

и строкой `- "127.0.0.1:9464:9464"` в `ports:` в `docker-compose.yml` (она там есть
закомментированной). Привязка к `127.0.0.1` на хосте обязательна по смыслу: наружу порт
мониторинга не публикуется; Prometheus на том же хосте, в той же docker-сети
(`buffer:9464`) или через SSH-туннель/reverse proxy. Токен: `openssl rand -hex 32 >
config/metrics.token` (или `"token": "…"` прямо в конфиге).

| Путь | Токен | Ответ |
|---|---|---|
| `GET /healthz` | нет | `200 ok`, пока процесс жив (liveness) |
| `GET /readyz` | нет | `200` или `503` с JSON `{"status":"ready"\|"not ready","checks":{…}}`: `serving` (gRPC принимает вызовы; при остановке — `503`), `config`, `store` (база открыта и читается), `file_storage_<tier>` (каталоги файлов доступны на запись), `file_storage_s3_bucket` (при S3-уровне: бакет доступен — HEAD с таймаутом 3 с, результат кешируется на 10 с) |
| `GET /metrics` | если задан | метрики в текстовом формате Prometheus |

`healthcheck` в compose по-прежнему использует gRPC health (`buffer-server healthcheck`) и не
зависит от этого listener.

**Метрики** (префикс `buffer_`; ни открытого текста, ни шифротекстов, ни паролей и токенов в них
нет, из пользовательских данных — только имя неймспейса, и его можно убрать
`"namespace_labels": false`):

| Метрика | Тип | Что это |
|---|---|---|
| `grpc_requests_total{method,code}` | counter | завершённые gRPC-вызовы (включая отклонённые rate limit и аутентификацией) |
| `grpc_request_duration_seconds{method,code}` | histogram | длительность вызова; у стримов — всё время жизни стрима (у `Subscribe` — часы, его квантили не смотреть) |
| `login_attempts_total{result}` | counter | `Login`: `success`, `failure`, `rate_limited` |
| `clips_pushed_total`, `clips_pushed_bytes_total` | counter | сохранённые клипы; байты шифротекста принятых чанков |
| `clips_fetched_total`, `clips_fetched_bytes_total` | counter | успешные `Fetch`; отданные байты |
| `files_uploaded_total`, `files_uploaded_bytes_total` | counter | завершённые загрузки файлов; принятые байты (с прерванными) |
| `files_downloaded_total`, `files_downloaded_bytes_total` | counter | успешные `Download`; отданные байты |
| `event_subscribers{namespace}` | gauge | открытые стримы событий |
| `online_devices{namespace}`, `devices{namespace}` | gauge | устройства онлайн; зарегистрированные (не отозванные) |
| `files{namespace}`, `files_used_bytes{namespace}`, `files_quota_bytes{namespace}` | gauge | файлы, занятая и доступная квота (квота и TTL файлов — с учётом `namespaces[].limits`) |
| `file_uploads{namespace}`, `files_reserved_bytes{namespace}` | gauge | идущие загрузки и прерванные (докачиваемые) загрузки и зарезервированная ими квота; в `files_used_bytes` не входит, занятая квота для новых загрузок — сумма обоих |
| `storage_used_bytes{tier}`, `storage_free_bytes{tier}` | gauge | занято сервером и свободно на диске: `primary` (`/data/files`), `large` (`large_files_dir`), `database` (`/data`) |
| `janitor_runs_total`, `janitor_run_duration_seconds`, `janitor_last_run_timestamp_seconds` | counter/histogram/gauge | проходы очистки (раз в минуту) |
| `janitor_deleted_total{kind}` | counter | удалено очисткой: `clips`, `files` (истёк TTL), `sensitive_clips` (истёк `sensitive_ttl_seconds`), `partial_uploads` (истёк `upload_resume_hours` или неймспейс удалён), `namespaces` (данные удалённых неймспейсов) |
| `config_reloads_total{result}` | counter | перечитывания конфига: `success`, `failure` (остался старый) |
| `cache_requests_total{kind,result}` | counter | горячий кэш (§6.6), `kind` = `clip` \| `file`: `hit`, `miss` — поиск в кэше; `error` — ошибка или таймаут Redis, открытый предохранитель, отброшенная запись (поиск, запись и удаление) |
| `cache_bytes_total{kind}` | counter | байты шифротекста, отданные из горячего кэша |
| `namespaces`, `build_info{version,goversion}` | gauge | число неймспейсов; версия |
| `client_*`, `telemetry_*` | разные | телеметрия клиентов — см. «Телеметрия клиентов» ниже |

Плюс стандартные `go_*` и `process_*`. Gauge-метрики из базы считаются в момент scrape
(только метаданные, без чтения шифротекстов), поэтому интервал scrape 30–60 с достаточен.

**Prometheus** (`prometheus.yml`):

```yaml
scrape_configs:
  - job_name: buffer
    scrape_interval: 30s
    authorization:
      type: Bearer
      credentials_file: /etc/prometheus/buffer-metrics.token   # тот же токен
    static_configs:
      - targets: ["127.0.0.1:9464"]     # или buffer:9464 в общей docker-сети
```

**Grafana / алерты** — полезные выражения:

* ошибки API: `sum by (method, code) (rate(buffer_grpc_requests_total{code!~"OK|Canceled"}[5m]))`;
* задержка unary-вызовов: `histogram_quantile(0.95, sum by (le, method) (rate(buffer_grpc_request_duration_seconds_bucket{method!~".*/(Subscribe|Push|Fetch|Upload|Download)"}[5m])))`;
* перебор паролей: `rate(buffer_login_attempts_total{result=~"failure|rate_limited"}[5m]) > 0.1`;
* заполнение квоты: `(buffer_files_used_bytes + buffer_files_reserved_bytes) / buffer_files_quota_bytes > 0.9`;
* место на диске: `buffer_storage_free_bytes < 2 * 2^30` (сравнить с `file_storage.min_free_disk_mb`);
* очистка встала: `time() - buffer_janitor_last_run_timestamp_seconds > 300`;
* конфиг не применился: `increase(buffer_config_reloads_total{result="failure"}[1h]) > 0`;
* трафик: `rate(buffer_files_uploaded_bytes_total[5m])`, `rate(buffer_clips_pushed_bytes_total[5m])`;
* готовность: blackbox-exporter на `http://127.0.0.1:9464/readyz` (ожидать `200`).

#### Grafana + Prometheus (профиль `monitoring`)

Готовый стек в том же `docker-compose.yml`, по умолчанию не запускается (как и `minio`):

| Сервис | Образ | Что делает |
|---|---|---|
| `prometheus` | `prom/prometheus:v3.15.0` | раз в 30 с забирает `buffer:9464/metrics` по внутренней docker-сети, хранит 30 дней (`PROMETHEUS_RETENTION`) в томе `prometheus-data`; правила алертов — `monitoring/prometheus/alerts.yml` (выражения выше). Порт наружу не публикуется |
| `grafana` | `grafana/grafana:13.2.4` | дашборды **Buffer → Buffer server** (`monitoring/grafana/dashboards/buffer.json`) и **Buffer → Buffer clients** (`buffer-clients.json`, телеметрия клиентов) и источники данных Prometheus и Loki подключаются автоматически; данные — в томе `grafana-data` |
| `loki` | `grafana/loki:3.5.3` | хранит отчёты об ошибках клиентов (телеметрия, см. ниже) 30 дней в томе `loki-data` (`monitoring/loki/loki.yml`: один процесс, файловое хранилище, `retention_period: 720h`); сервер пишет в него по внутренней docker-сети (`telemetry.loki_url`), читает только Grafana. Порт наружу не публикуется |
| `grafana-cert` | `alpine:3.24.2` | только для HTTPS: копирует сертификат Let's Encrypt сервера для Grafana (см. ниже) |

Все — с read-only файловой системой, `no-new-privileges` и `cap_drop: [ALL]`. В Grafana
выключены анонимный доступ, регистрация, Gravatar, отправка статистики, проверка обновлений и
загрузка плагинов при старте.

```bash
# 1. В config/config.json: "metrics": {"listen": "0.0.0.0:9464", "token_file": "/config/metrics.token"}
openssl rand -hex 32 > config/metrics.token
# 2. Тот же токен — для Prometheus (файл в .gitignore). Prometheus работает как nobody (65534):
cp config/metrics.token monitoring/buffer-metrics.token
sudo chown root:65534 monitoring/buffer-metrics.token && sudo chmod 0640 monitoring/buffer-metrics.token
# 3. Пароль администратора Grafana (пользователь admin); без него Grafana не стартует:
cp .env.example .env     # если .env ещё нет; иначе дописать строку ниже
echo "GRAFANA_ADMIN_PASSWORD=$(openssl rand -hex 16)" >> .env
# 4. Отчёты об ошибках клиентов — в Loki (иначе они пишутся в лог сервера):
#    в config/config.json: "telemetry": {"loki_url": "http://loki:3100"}
# 5. Запуск; metrics.* и telemetry.loki_url применяются только после перезапуска buffer:
docker compose restart buffer
docker compose --profile monitoring up -d
```

Строку `127.0.0.1:9464:9464` в `ports:` сервиса `buffer` для этого раскомментировать не нужно.
Если файла `monitoring/buffer-metrics.token` нет, `prometheus` не стартует с ошибкой про
отсутствующий путь (каталог вместо файла Docker не создаёт). Проверка: в Grafana цель видна на
панели «Server» (`UP`), в Prometheus — `docker compose exec prometheus wget -qO- localhost:9090/api/v1/targets`.
Пароль из `.env` применяется только при первом запуске (когда создаётся база Grafana); потом
его меняют в интерфейсе или `docker compose exec grafana grafana cli admin reset-admin-password <новый>`.
Дашборд редактируется в JSON-файле (изменения в интерфейсе не сохраняются), Grafana перечитывает
его раз в минуту; после правки `prometheus.yml`/`alerts.yml` — `docker compose restart prometheus`.
Срабатывания алертов видны в Grafana (Alerting → Alert rules, источник «Prometheus») и в
Prometheus; отправка в Telegram — отдельный профиль `telegram` (ниже).

**Алерты в Telegram (профиль `telegram`).** Сервис `alertmanager` (`prom/alertmanager:v0.34.1`,
конфиг и шаблон сообщения — `monitoring/alertmanager/`) получает алерты от Prometheus и шлёт их
ботом в Telegram: текст из `summary`/`description` правил (по-русски), повтор раз в 4 часа, пока
алерт активен, и сообщение «решено» после. Бот создаётся у @BotFather; получатель должен сам
нажать **Start** у бота (писать первым по `@username` боты не могут), после этого его числовой
chat id виден в `https://api.telegram.org/bot<токен>/getUpdates` (`message.chat.id`).

```bash
umask 077
echo '<токен от BotFather>' > monitoring/telegram-bot.token
echo '<chat id>'            > monitoring/telegram-chat.id
sudo chown root:65534 monitoring/telegram-*.* && sudo chmod 0640 monitoring/telegram-*.*
docker compose --profile monitoring --profile telegram up -d
# тестовое сообщение:
docker compose exec alertmanager amtool alert add BufferTest severity=info \
  --annotation=summary='Тестовый алерт' --alertmanager.url=http://127.0.0.1:9093
```

**Доступ.** По умолчанию Grafana опубликована только на loopback хоста (`127.0.0.1:3000`), с
рабочей машины — через SSH-туннель:

```bash
ssh -L 3000:127.0.0.1:3000 user@server     # затем http://localhost:3000
```

Чтобы открыть её наружу, в `.env`: `GRAFANA_PORT=15001` (порт на всех интерфейсах хоста) —
только вместе с HTTPS и стойким паролем.

**HTTPS** (`.env`, при `tls.mode: "acme"` у сервера): Grafana использует тот же сертификат
Let's Encrypt, что и Buffer.

```bash
GRAFANA_PROTOCOL=https
BUFFER_DOMAIN=buffer.example.com           # = tls.domain
GRAFANA_PORT=15001
GRAFANA_ROOT_URL=https://buffer.example.com:15001/   # если порт на хосте не 3000
```

Кэш autocert сервера лежит в томе `buffer-data` (`/data/acme/<домен>`: закрытый ключ и цепочка
сертификатов в одном PEM-файле — Grafana принимает его и как `cert_file`, и как `cert_key`).
`/data` доступен только root, поэтому `grafana-cert` монтирует том только для чтения, при старте
и раз в час копирует файл в том `grafana-certs` (владелец — uid 472 Grafana, режим `0440`), если
он изменился; Grafana проверяет файл раз в 10 минут, так что продление подхватывается без
перезапуска. Grafana ждёт появления сертификата: autocert выпускает его при первом
TLS-подключении к серверу, так что сначала нужно, чтобы к Buffer подключился хоть один клиент
(`docker compose logs grafana-cert` подскажет). При `self-signed` / `files` и для локальных
стендов оставьте `GRAFANA_PROTOCOL=http` (по умолчанию) и доступ через loopback/SSH-туннель.

#### Телеметрия клиентов

Приложения (с версии 1.6) раз в несколько минут отправляют **своему** серверу Buffer
(`TelemetryService.Report`, CONTRACT.md §15, с обычной авторизацией устройства) агрегированные
счётчики и гистограммы и отчёты об ошибках и падениях. Сторонних сервисов нет: данные остаются у
владельца сервера.

* **Что отправляется:** платформа, грубая версия ОС, версия приложения и `buffer_core`, модель
  устройства (например, «Pixel 8»), режим сборки; счётчики успешных и неудачных отправок/получений
  клипов и файлов (с классом ошибки: сеть, таймаут, лимит, размер, авторизация, нет ключа, сервер),
  доставок по локальной сети, переподключений, восстановлений офлайн-кэша; задержки отправки и
  получения, время подключения и запуска; отчёты об ошибках — тип исключения, **очищенное**
  сообщение, **очищенный** стек, отпечаток (fingerprint), число повторов.
* **Что не отправляется никогда:** содержимое клипов и файлов, имена файлов, пароли, ключи,
  токены. Сообщения и стеки очищаются на устройстве до постановки в очередь: пути сокращаются до
  имени файла, URL, e-mail, длинные токены и строки в кавычках заменяются, сообщения исключений,
  содержащих входные данные (например, `FormatException`), отбрасываются; сообщение ≤ 1024
  символов, стек ≤ 16 КиБ.
* **Отключение.** В настройках клиента — переключатель «Отправлять отчёты об ошибках и метрики»
  (по умолчанию **включён**); выключен — ничего не собирается и не отправляется, накопленная
  очередь удаляется. На сервере — `"telemetry": {"enabled": false}` (на лету): клиенты получают
  ответ «выключено» и до перезапуска приложения больше не отправляют. Старые серверы (< 1.6)
  отвечают `UNIMPLEMENTED`, и клиент молча перестаёт отправлять.
* **На сервере** метрики хранятся только в агрегированном виде и выдаются в `/metrics`
  (метки — платформа, версия приложения, неймспейс при `metrics.namespace_labels`); идентификатор
  устройства в них не попадает. В отчётах об ошибках устройство — ключевой хеш (16 hex-символов
  HMAC от секрета сервера), а не `device_id`. Лимиты: 6 отчётов в минуту на устройство, запрос
  ≤ 512 КиБ.

| Метрика | Тип | Что это |
|---|---|---|
| `client_reports_total{platform,app_version}` | counter | принятые отчёты |
| `client_active_devices{platform,app_version}` | gauge | устройства, приславшие отчёт за последние 24 ч (по последней версии; учитывается до 10 000 устройств) |
| `client_pushes_total`, `client_pulls_total`, `client_file_uploads_total`, `client_file_downloads_total` `{…,result}` | counter | отправки/получения клипов и файлов с точки зрения клиента: `ok` или класс ошибки `network`, `timeout`, `rate_limited`, `too_large`, `auth`, `no_key`, `server`, `other` |
| `client_lan_deliveries_total{…,result}` | counter | доставки по локальной сети: `ok` (хотя бы одному устройству рядом), `failed` |
| `client_bt_deliveries_total{…,result}` | counter | доставки по Bluetooth LE: `ok` (хотя бы одному устройству рядом), `failed` |
| `client_reconnects_total` | counter | переподключения потока событий после обрыва |
| `client_cache_restores_total{…,result}` | counter | восстановление офлайн-кэша при запуске: `hit`, `miss` |
| `client_push_duration_seconds`, `client_fetch_duration_seconds`, `client_connect_duration_seconds`, `client_startup_duration_seconds` | histogram | задержка отправки и получения клипа, время до живого потока событий, время запуска до показа содержимого (корзины 0,05…30 с) |
| `client_errors_total{platform,app_version,kind}` | counter | ошибки и падения: `dart_exception`, `flutter_error`, `isolate_error`, `native_crash`, `anr`, `other` (версия — та, в которой произошла ошибка) |
| `telemetry_reports_total{result}` | counter | вызовы `Report`: `accepted`, `rate_limited`, `invalid`, `disabled` |
| `telemetry_ignored_samples_total` | counter | счётчики/гистограммы с неизвестными серверу именами (новые клиенты) — игнорируются |
| `telemetry_loki_entries_total{result}` | counter | отчёты для Loki: `sent`, `dropped_queue_full`, `dropped_push_failed` |

У всех `client_*` есть метки `platform` (`android`, `ios`, `macos`, `windows`, `linux`) и
`app_version` (`MAJOR.MINOR.PATCH[-pre]`, без build-метаданных; не больше 32 разных версий,
из них не больше 4 новых от одного устройства, дальше — `other`) и, при `metrics.namespace_labels`, `namespace`.

**Отчёты об ошибках** с `telemetry.loki_url` уходят в Loki пачками (до 100 записей или раз в
секунду, очередь 1000 записей; при переполнении или недоступности Loki записи отбрасываются и
считаются в `telemetry_loki_entries_total`, при остановке сервера очередь дописывается). Метки
потока: `job="buffer-client"`, `platform`, `app_version`, `kind` (+ `namespace`); строка — JSON с
полями `kind`, `type`, `message`, `stack`, `fingerprint`, `count`, `fatal`, `occurred_at`,
`app_version`, `client_app_version`, `platform`, `os_version`, `device_model`, `core_version`,
`build_mode`, `device` (хеш) и `namespace` (только при `metrics.namespace_labels`). Без Loki те же
поля пишутся в лог сервера строкой `client error report` (уровень INFO).

Дашборд **Buffer clients**: версии и платформы активных устройств, доля успешных
отправок/получений по платформам и версиям, классы ошибок, p50/p95 задержек и времени
подключения/запуска, доля доставок по LAN, переподключения, попадания офлайн-кэша, ошибки по видам
и версиям, топ отпечатков ошибок и последние отчёты (из Loki). Алерты: `BufferClientCrashSpike`
(≥ 5 падений/зависаний за час у одной версии и платформы), `BufferTelemetryLokiDrops`.
Хранение в Loki — 30 дней (`limits_config.retention_period` в `monitoring/loki/loki.yml`, после
правки — `docker compose restart loki`); Loki принимает записи не старше 7 дней.

### 6.6 Горячий кэш Redis (необязательно)

**Коротко: для обычной установки (база bbolt и файлы на локальном SSD) кэш не ускоряет сервер —
включать его не нужно.** Свежие клипы и небольшие файлы и так читаются из page cache ОС: чтение
клипа из bbolt — единицы микросекунд, а поход в Redis — это ещё один сетевой round-trip.
Замеры (бенчмарки ниже, Apple M4 Pro; Redis — эмуляция miniredis по loopback TCP, настоящий
Redis отвечает быстрее, но порядок тот же):

| Операция | Без кэша | С Redis (попадание) |
|---|---|---|
| `Fetch` клипа 1 КиБ | 78 мкс | 105 мкс |
| `Fetch` клипа 512 КиБ | 202 мкс | 358 мкс |
| `Download` файла 64 КиБ | 118 мкс | 145 мкс |
| `Push` клипа 1 КиБ (запись в кэш асинхронна) | 9,5 мс | 9,4 мс (в пределах шума: время — это fsync bbolt) |

Кэш имеет смысл, если файлы лежат далеко: `file_storage.s3.applies_to: "all"` (каждое скачивание
небольшого файла — это GET в S3/MinIO) или медленный сетевой диск.

**Что кэшируется.** Только шифротекст: зашифрованные на клиенте чанки свежих клипов
(запись при успешном `Push`, заполнение при промахе `Fetch`) и небольших файлов (после
завершённой загрузки и при промахе `Download`), не больше `max_clip_bytes` / `max_file_bytes`
(по умолчанию 1 МиБ). Метаданные (кто, когда, видимость, срок, подписи) всегда читаются из
bbolt — сервер сначала проверяет по базе, что элемент существует и не истёк, и только потом
берёт чанки из кэша. Поэтому удалённый, вытесненный или истёкший элемент не отдаётся, даже
если инвалидация в Redis не дошла; кроме того, запись в кэше привязана к `received_at`
элемента, и после удаления и повторного создания с тем же id старые данные не подхватятся.

* Время жизни записи — `clip_ttl` / `file_ttl` (по умолчанию 24 ч), но никогда не дольше срока
  самого элемента: `clip_ttl_hours` (кроме закреплённых), `file_ttl_hours` и, главное,
  `sensitive_ttl_seconds` чувствительных клипов — их TTL в Redis не позже `expires_at`.
* Инвалидация: `DeleteClip`, вытеснение по `history_size` (в том числе при откреплении),
  истечение клипов, чувствительных клипов и файлов (очистка), `DeleteFile`, удаление данных
  убранного из конфига неймспейса, удаление файла без blob при старте.
* Ключи: `buffer:<id инстанса>:<неймспейс>:c|f:<id>`, где id инстанса — 16 hex-символов от
  SHA-256 серверного секрета тома `/data` (сам секрет не раскрывается). После сброса `/data`
  сервер не увидит записи предыдущего инстанса — они просто истекут.
* **Fail-open.** Ошибка или таймаут Redis никогда не роняют запрос: поиск в кэше ждёт не дольше
  `op_timeout` (50 мс) и превращается в промах, запись и удаление идут в фоне (очередь до 1024
  операций, при переполнении отбрасываются). После 5 ошибок подряд предохранитель на 10 с
  перестаёт обращаться к Redis (в логе одно предупреждение на сбой и сообщение о
  восстановлении). Недоступность Redis не влияет на `/readyz` и healthcheck; сервер стартует и
  без Redis. Метрики — `buffer_cache_requests_total{kind,result}` и `buffer_cache_bytes_total`
  (§6.5).

**Включение (профиль `redis`).** Сервис `redis` (`redis:8.10.2-alpine`, `REDIS_IMAGE` — любой
совместимый образ, например Valkey) без опубликованных портов, только во внутренней сети
`cache` вместе с `buffer`; без сохранения на диск (`save ""`, `appendonly no`), с лимитом памяти
`REDIS_MAXMEMORY` (по умолчанию `256mb`) и вытеснением `allkeys-lru`; read-only файловая
система, `cap_drop: [ALL]`, `no-new-privileges`, запуск от uid 999, healthcheck. Пароль
читается из файла и попадает только в конфиг Redis на tmpfs (не в командную строку и не в
`docker inspect`).

```bash
# 1. Пароль (только hex-символы; файл в .gitignore). Redis в контейнере — uid 999, buffer — root:
umask 077
openssl rand -hex 32 > config/redis.password
sudo chown 999 config/redis.password && sudo chmod 0400 config/redis.password
# 2. В config/config.json:
#    "cache": {"redis": {"addr": "redis:6379", "password_file": "/config/redis.password"}}
# 3. Лимит памяти — по желанию, в .env: REDIS_MAXMEMORY=512mb
# 4. Запуск; cache.* применяется только после перезапуска buffer:
docker compose --profile redis up -d
docker compose restart buffer
docker compose logs buffer | grep "hot cache"      # hot cache enabled config="redis cache addr=redis:6379 …"
```

Проверка: после нескольких `Fetch` растёт `buffer_cache_requests_total{result="hit"}`;
`docker compose exec redis sh -c 'REDISCLI_AUTH=$(cat /run/secrets/redis_password) redis-cli info keyspace'`.
Выключение — убрать `cache` из конфига и `docker compose restart buffer` (сервис `redis`
можно остановить: `docker compose --profile redis stop redis`).

### 6.7 Производительность: бенчмарки

```bash
cd server
go test ./internal/service ./internal/store/bolt -run '^$' -bench . -benchmem   # горячие пути
go test ./internal/service -run '^$' -bench ListHistory -cpuprofile cpu.out -memprofile mem.out
go tool pprof -top cpu.out
make bench BENCH_ARGS="--mb 64 --rtt 0,60 --clients go"   # передача файлов через прокси с RTT
```

Сервисные бенчмарки (`internal/service/bench_test.go`) гоняют настоящий gRPC (bufconn, те же
транспортные настройки, что в продакшене, `internal/transport`) поверх bbolt и файлового
хранилища: `Push`/`Fetch` небольших клипов, `Fetch` 512 КиБ и 3 МиБ, `ListHistory` на 50
клипов, `Download` 64 КиБ и 8 МиБ, рассылка события 200 подписчикам (`HubFanout`,
`SubscribeFanout`), проход очистки (`Sweep`), и те же операции с Redis (`*Redis`).
Время `Push` почти целиком — fsync bbolt (на macOS — `F_FULLFSYNC`, ~9 мс; на Linux с SSD
обычно 1–2 мс). Передача файлов упирается в сеть: локально ~800–1000 МБ/с, при RTT 60 мс
~90 МБ/с на поток (окна gRPC 8/16 МиБ) — больше, чем дают мобильные сети.

---

## 7. Клиент (Flutter)

### 7.1 Стек

| Задача | Пакет |
|---|---|
| Состояние, DI | `flutter_riverpod` (+ `riverpod_generator`) |
| Навигация | `go_router` |
| gRPC | `grpc`, `protobuf` |
| Криптография | `cryptography`, `cryptography_flutter`, `sodium_libs` (Argon2id) |
| Безопасное хранилище | `flutter_secure_storage` |
| Список неймспейсов, настройки | `shared_preferences` |
| Офлайн-кэш (история, устройства, файлы) | `sqlite3` (SQLite, нативная библиотека через build hook) |
| Буфер обмена (текст + изображения) | `super_clipboard` |
| Отслеживание изменений буфера (ПК) | `clipboard_watcher` |
| Глобальные хоткеи (ПК) | `hotkey_manager` |
| Трей, окно, автозапуск (ПК) | `tray_manager`, `window_manager`, `launch_at_startup` |
| Уведомления | `flutter_local_notifications` |
| Локализация | `flutter_localizations`, `intl` (ru, en) |
| Тесты | `flutter_test`, `mocktail`, `integration_test`, golden-тесты (`alchemist`) |

### 7.2 Слои

```
client/
  packages/buffer_core/            чистый Dart, без Flutter
    lib/src/crypto/                Argon2id, HKDF, X25519, AES-GCM STREAM, device_proof
    lib/src/api/                   сгенерированный gRPC + ChannelFactory (TLS, пиннинг)
    lib/src/auth/                  AuthManager: login, refresh singleflight, logout
    lib/src/keys/                  KeyManager: эпохи, конверты, ответы на KeyRequested
    lib/src/sync/                  SyncEngine: push, fetch, subscribe+reconnect, дедуп
    lib/src/namespaces/            NamespaceRepository (абстракция над хранилищем)
    lib/src/storage/               SecureStore / KvStore (реализации в app), LocalCache (SQLite)
  app/
    lib/ui/theme/                  токены дизайна из design/DESIGN.md
    lib/ui/screens/…               экраны (см. дизайн)
    lib/ui/widgets/…               компоненты
    lib/platform/                  clipboard, hotkeys, tray, notifications
    lib/providers/                 Riverpod-провайдеры
```

### 7.3 Неймспейсы на клиенте

* Модель: `{id, server_url, name, label, color, pinned_cert_sha256?, device_id, last_used_at}`.
* Добавление: URL + имя → `GetNamespaceParams` (проверка сертификата; для самоподписанного —
  диалог TOFU с отпечатком) → ввод пароля → Argon2id (индикатор прогресса) → `Login` →
  получение/создание `K_ns`.
* **Ссылка подключения** `buffer://host:port/<name>#fp=<sha256>` из лога сервера (§6.1)
  принимается в поле «Адрес сервера», при открытии как deep link и при сканировании QR-кода
  (моб.). Адрес и имя заполняются сами, отпечаток закрепляется без диалога TOFU, остаётся
  ввести пароль. Если отпечаток из ссылки не совпадает с сертификатом сервера, подключение
  блокируется — кроме случая, когда сертификат валиден по системным CA для DNS-имени сервера:
  тогда неймспейс добавляется без пина (режим CA). Сертификат, валидный по CA, без `#fp=`
  не закрепляется (TOFU только для невалидных по CA).
* Миграция на CA: у закреплённого неймспейса с DNS-именем (не IP и не `localhost`) сервер
  предъявил другой лист, но цепочка проходит системную проверку CA и имени хоста → подключение
  принимается, `pinned_cert_sha256` удаляется и сохраняется, дальше — обычная проверка CA
  (продление Let's Encrypt с новым ключом не требует действий). Иначе — «Сертификат сервера
  изменился».
* Активен ровно один. Переключение: отписка от стрима текущего, подписка на новый; токены и ключи
  остальных неймспейсов остаются в хранилище, повторно пароль не нужен (пока жив refresh).
* Один и тот же `name` на разных серверах — разные неймспейсы.

### 7.4 Поведение «Вставить» / «Скопировать»

* **Вставить**: читаем локальный буфер (если в нём несколько форматов — отправляется изображение,
  если оно есть, иначе текст; приоритет настраивается), шифруем, `Push`, оптимистично показываем
  карточку со статусом.
* **Скопировать**: берём последний клип (из кэша, если уже расшифрован, иначе `Fetch`),
  расшифровываем, пишем в локальный буфер, тост «Скопировано».
* Новые клипы приходят через `Subscribe`; на ПК при включённом «Автоприёме» сразу пишутся в
  системный буфер.
* Офлайн: кнопка «Вставить» ставит клип в очередь (1 элемент, последний), отправка при
  восстановлении связи. Статус соединения всегда виден в шапке.
* **Доставка по локальной сети** (настройка, по умолчанию вкл.; spec/lan.md): если устройства
  неймспейса в одной сети Wi‑Fi/LAN, клип параллельно с `Push` уходит им напрямую (UDP-маяки +
  TCP, рукопожатие на ключах из `proof_key` и ключах устройств) — тот же зашифрованный и
  подписанный клип с тем же `clip_id`, поэтому он появляется сразу и даже без сервера; поздний
  `ClipAdded` от сервера не дублирует уведомление/автоприём. Android, macOS, Windows, Linux
  (на iOS пока выключено).
  Файлы тоже: загружаемый файл сразу анонсируется соседям (появляется в ленте и без сервера), а
  скачивание сначала пробует устройство рядом — отправителя или того, кто файл уже скачал. Сосед
  не хранит шифротекст: он заново шифрует свою локальную копию тем же заголовком (детерминированно
  даёт те же байты) и отдаёт её только если `chunks_hash` всей копии совпал с проверенным значением;
  получатель проверяет всё как при скачивании с сервера, при любой ошибке продолжает с сервера с
  последнего проверенного чанка.
  Обнаружение учитывает реальную маску подсети (хот-спот iPhone 172.20.10.0/28 и т. п.), не шлёт
  маяки в VPN-туннели и дополнительно шлёт их адресно устройствам, с которыми уже было
  подтверждённое соединение (помогает, когда VPN режет broadcast).
* **Bluetooth** (настройка рядом, по умолчанию вкл.; spec/bt.md): если общей сети нет, тексты,
  небольшие картинки и файлы до 2 МБ уходят устройствам рядом по Bluetooth LE — тот же протокол
  сессии, что и по LAN, поверх GATT. Приоритет для каждого устройства: LAN → Bluetooth → сервер;
  `Push` на сервер всегда идёт параллельно, дубликаты отсекаются по `clip_id`/`file_id`.
  Устройства находят друг друга по меняющейся метке в рекламном пакете, которую могут сопоставить
  с устройством только участники неймспейса. Android, iOS, macOS, Windows; Linux только
  отправляет и скачивает (без роли периферии). На экране «Устройства» — «Рядом по Bluetooth: N».

### 7.4.1 Локальный кэш (офлайн)

История (с расшифрованным содержимым), список устройств, текущая эпоха и лента файлов
хранятся локально в SQLite (`cache.sqlite3` в каталоге поддержки приложения;
`SqliteLocalCache`, схема версионируется через `PRAGMA user_version` с миграциями). При
запуске они показываются сразу, до сети — приложение без связи открывается со всеми данными.
После подключения `ListHistory` / `ListFiles` сверяют кэш с сервером (удалённые клипы и файлы
исчезают, обновляются закрепления и сроки), а уже расшифрованные клипы повторно не
скачиваются (`Fetch` только для новых). Восстановленные клипы не считаются новыми: нет
`ClipAddedEvent`, автоприём их не копирует.

* Каждая строка зашифрована AES-256-GCM случайным ключом кэша неймспейса из secure storage
  (`buffer.ns.<id>.cache_key`); AAD связывает id неймспейса, таблицу и id строки. В файле нет
  ни содержимого, ни имён отправителей, ни метаданных файлов (имена файлов заново
  расшифровываются `K_ns` при загрузке).
* Чувствительные клипы (CONTRACT.md §13.2) в кэш не попадают вовсе; содержимое больше 8 МиБ не
  кэшируется (скачивается заново). Свои клипы, ещё не принятые сервером, не кэшируются.
* Изменения пишутся пакетами (≈300 мс) и при сворачивании приложения. Кэш неймспейса
  стирается (строки + ключ) при выходе, отзыве устройства, требовании пароля и удалении
  неймспейса; без ключа или при ошибке расшифровки строки отбрасываются.

### 7.5 Файлы (лента файлов)

Кроме общего буфера, участники неймспейса могут **делиться файлами**. Это отдельная
**лента файлов** — она не смешивается с историей клипов и не вытесняет её.

**Как поделиться:**
* кнопка «Поделиться файлом» → системный выбор файла (любой тип);
* на мобильных — системное меню **«Поделиться» → Buffer** (Android: intent `ACTION_SEND` /
  `ACTION_SEND_MULTIPLE`; iOS: Share Extension) — файл уходит в ленту активного неймспейса;
* на ПК — **перетаскивание** (drag&drop) файлов в окно приложения.
Несколько файлов = несколько независимых загрузок. Перед отправкой клиент сверяет размер с
`ServerLimits.max_file_bytes` и показывает понятную ошибку о превышении размера или квоты.

**Как получить:** в ленте видны имя, размер, отправитель, время и «удалится через N дн.». Любой
участник может скачать файл — в папку по умолчанию (настраивается; по умолчанию «Загрузки», на
iOS — папка приложения в «Файлах») или через «Сохранить как…» с выбором пути. Любой участник
может удалить файл для всех.

**Шифрование** (spec/crypto.md §13): тот же STREAM AES-256-GCM ключом `K_ns` текущей эпохи и
чанками по 1 MiB, что и у клипов, но с отдельной меткой `buffer/v1/file` в каноническом
заголовке. **Имя файла, MIME-тип и время изменения тоже зашифрованы** (`encrypted_meta`).
Сервер видит только размер, число чанков, устройство-отправителя, время и номер эпохи.

**Надёжность:**
* Загрузка — клиентский стрим, как `Push`: сервер пишет чанки во временную область и
  публикует файл атомарно только после последнего чанка. **Докачка загрузки (v1.2):** при
  обрыве сервер хранит принятые целые чанки `limits.upload_resume_hours` (24 ч); клиент узнаёт
  `next_chunk` через `GetUploadStatus` и продолжает стрим сообщением `resume{file_id, from_chunk}`
  с тем же заголовком и теми же nonce. Повторно зашифрованный чанк обязан совпасть побайтно с
  отправленным ранее (клиент хранит `SHA-256` каждого шифротекста); если исходный файл
  изменился — загрузка начинается заново с новым `file_id` и новыми nonce (spec/crypto.md §13.8).
* Скачивание — потоковое, чанк за чанком: каждый чанк проверяется (AEAD) и дописывается во
  временный файл; переименование в итоговое имя — только после проверки последнего чанка.
  При обрыве (мобильная сеть, сон) — **докачка** с `from_chunk`. Пока файл не проверен
  полностью, его нет под итоговым именем.
* Имя из метаданных недоверенное: перед сохранением клиент его **санитизирует** (разделители
  путей, управляющие символы, зарезервированные имена Windows, ≤ 255 байт) и при совпадении
  добавляет суффикс ` (1)`, ` (2)`, …

**Хранение и лимиты на сервере:** файлы лежат в томе `/data` (`/data/files/<ns>/…`) за
интерфейсом blob-хранилища (S3/MinIO можно добавить позже); крупные файлы можно вынести на
отдельный диск (`file_storage`, §6.1). Если на диске сервера нет места, загрузка отклоняется
с `STORAGE_FULL` (это не квота неймспейса — клиент показывает «На сервере закончилось место,
попробуйте позже»). Лимиты: размер файла
`limits.max_file_mb` (100 МБ), срок жизни `limits.file_ttl_hours` (7 дней, удаляет фоновый
janitor), квота на неймспейс `limits.files_quota_mb` (2 ГБ) — загрузка сверх квоты
отклоняется, чужие файлы ради места не удаляются. События `FileAdded` / `FileDeleted` приходят
всем устройствам.

**Эпохи:** после ротации ключа старые файлы остаются читаемыми старым ключом (клиенты хранят
ключи прошлых эпох). Новому устройству держатели ключей досылают конверты и для старых эпох,
на которые ещё ссылаются живые файлы/клипы; без такого ключа файл показывается как «Нет ключа».

---

## 8. Горячие клавиши и системный буфер на ПК

Требование «на ПК работают Ctrl+C / Ctrl+V» реализуется так, чтобы **не перехватывать**
системные сочетания (это ломает другие приложения и требует прав Accessibility на macOS):

1. **Автоотправка (Ctrl/Cmd+C)**: `clipboard_watcher` ловит изменение системного буфера
   (macOS — `NSPasteboard.changeCount`, Windows — `AddClipboardFormatListener`, Linux — X11/Wayland
   события). Новое содержимое автоматически отправляется в активный неймспейс.
2. **Автоприём (Ctrl/Cmd+V)**: при событии `ClipAdded` от другого устройства клип
   расшифровывается и записывается в системный буфер — пользователь просто жмёт Ctrl/Cmd+V в
   любом приложении.
3. **Защита от петли**: SHA-256 содержимого последнего записанного нами клипа; изменение буфера с
   тем же хэшем не отправляется. Также игнорируются изменения в течение 300 мс после нашей записи.
4. **Явные глобальные хоткеи** (настраиваемые, через `hotkey_manager`):
   `Ctrl/Cmd+Shift+C` — «Вставить» (отправить текущий буфер),
   `Ctrl/Cmd+Shift+V` — «Скопировать» (забрать общий).
5. Переключатели «Автоотправка» и «Автоприём» — в настройках и в меню трея. Пауза синхронизации
   на 5/15/60 минут (например, при копировании паролей). Опция «Не отправлять содержимое из
   менеджеров паролей» (учёт `org.nspasteboard.ConcealedType` на macOS и
   `ExcludeClipboardContentFromMonitorProcessing` на Windows).
6. Приложение живёт в трее; окно можно закрыть, синхронизация продолжается.

На **мобильных** фоновый доступ к буферу ограничен ОС (iOS показывает баннер вставки,
Android 10+ запрещает чтение в фоне), поэтому там — кнопки «Вставить» / «Скопировать»,
уведомление о новом клипе с действием «Скопировать» (Android) и системный Share-sheet
«Отправить в Buffer».

---

## 9. Структура репозитория

```
Buffer/
  README.md                    этот план
  design/                      DESIGN.md + mockups.html (макеты всех экранов)
  spec/crypto.md               нормативная спецификация протокола шифрования
  proto/buffer/v1/*.proto      единый контракт
  buf.yaml, buf.gen.yaml
  testvectors/*.json           общие тест-векторы криптографии (Go ⇄ Dart)
  server/                      Go-модуль
  client/
    packages/buffer_core/      Dart-ядро
    app/                       Flutter-приложение
  docker-compose.yml           запуск сервера: docker compose up (§6.1)
  config/
    config.example.json        пример со всеми полями и значениями по умолчанию
    config.schema.json         JSON Schema для автодополнения и проверки в IDE
    config.json                реальный конфиг (в .gitignore)
  integration/                 сценарии интеграционных тестов
  Makefile                     make proto | test | test-server | test-client | it | lint
  .gitignore                   config/config.json, данные, сборки
  .github/workflows/ci.yml     lint + unit + integration на Linux/macOS/Windows
```

---

## 10. Стратегия тестирования

**Цель покрытия**: сервер ≥ 85 % строк (`go test -cover`), `buffer_core` ≥ 90 %,
UI — виджет-тесты на каждый экран и golden-тесты на каждый экран в светлой/тёмной теме и в
compact/expanded раскладке.

### 10.1 Unit — сервер (Go, `testing` + `testify`, table-driven, `-race`)

| Модуль | Что проверяем |
|---|---|
| config | строгий JSON (неизвестные поля, дубли имён, ровно одно из `password`/`password_hash`), дефолты, сообщения об ошибках с `строка:колонка`, автохэширование: перезапись сохраняет остальные поля, порядок, владельца и права, атомарна; фолбэк при read-only файле; watcher: применение валидного и отклонение невалидного конфига |
| passhash | формат `$buffer$v1$…` (парсинг, битые строки), совпадение с `pkg/e2e` и тест-векторами, оценка стойкости, `--generate` |
| bootstrap | ключи/сертификат создаются один раз и переиспользуются при рестарте, права 0600 |
| auth | верный/неверный `auth_secret`, константное сравнение, фиктивная соль, rate limit, задержки |
| token | выпуск/проверка JWT, истечение, неверная подпись, смена `pwv`, ротация refresh, reuse → отзыв семьи |
| store (bolt + memory, общий contract-test) | CRUD устройств, эпохи CAS, конверты, клипы, история, TTL |
| hub | fan-out по неймспейсам, изоляция неймспейсов, seq и resume, presence, медленный подписчик |
| services | каждый RPC: happy path + все коды ошибок (через `bufconn`) |
| interceptors | нет токена, просроченный, чужой неймспейс, отозванное устройство |
| pkg/e2e | тест-векторы, round-trip, порча чанка/порядка/AAD → ошибка |

### 10.2 Unit — клиент

| Модуль | Что проверяем |
|---|---|
| crypto | те же `testvectors/*.json`, round-trip, негативные кейсы |
| AuthManager | login, refresh singleflight, reuse → logout, `SessionInvalidated` → запрос пароля |
| ConnectLink | парсинг `buffer://…#fp=`, битые ссылки, несовпадение отпечатка |
| KeyManager | первое устройство создаёт эпоху, гонка эпох, ответ на `KeyRequested`, отказ при неверном `device_proof`, ротация |
| SyncEngine | push/fetch чанками, дедуп, петля автоотправки, офлайн-очередь, reconnect с `resume_after_seq` |
| NamespaceRepository | добавление, переключение активного, удаление с очисткой секретов |
| UI | виджет-тесты состояний всех экранов (загрузка, ошибка, пусто, данные), golden-тесты |

Мок-сервер для клиента: фейковые реализации сгенерированных gRPC-клиентов (`mocktail`) +
in-process Dart gRPC-сервер-заглушка для тестов стримов.

### 10.3 Интеграционные (после готовности обеих сторон)

1. **Go e2e** (`integration/go`): реальный `buffer-server` (bolt во временной папке, TLS со
   сгенерированным сертификатом) + несколько `pkg/testclient`:
   логин, неверный пароль, rate limit, 3 устройства обмениваются текстом и 15 МБ картинкой,
   новое устройство получает ключ, отзыв устройства → ротация эпохи, смена пароля правкой config.json на лету →
   `SessionInvalidated`, reuse refresh, reconnect стрима, изоляция неймспейсов, сервер не хранит
   открытый текст (скан файла БД на известную строку).
2. **Dart ⇄ Go interop** (`client/packages/buffer_core/test/integration`): `buffer_core` против
   реального сервера; смешанная группа Go-клиент + Dart-клиент шлют друг другу клипы и конверты.
3. **Flutter integration_test** (`client/app/integration_test`) на macOS, Windows, Linux (CI) и
   Android-эмуляторе: добавление неймспейса, TOFU, вход, «Вставить»/«Скопировать», переключение
   неймспейса, автоотправка/автоприём на десктопе через реальный системный буфер.
4. **Docker smoke** (`integration/docker`, в CI на Linux): `docker compose up -d --wait` с
   тестовым конфигом (один неймспейс с `password`, второй — с `password_hash`) → healthcheck
   зелёный → Go-клиент логинится в оба, делает push/fetch → проверка, что в `config.json`
   больше нет открытого пароля и владелец и права файла не изменились → правка конфига
   (новый неймспейс) применяется без рестарта → `docker compose down && up`: ключи и сертификат
   из тома те же. `smoke_minio.sh` — то же с профилем `minio`: buffer ходит в MinIO по
   `http://minio:9000` через внутреннюю docker-сеть (порт MinIO не опубликован), загрузка,
   прерванная загрузка + докачка, перезапуск buffer.
   S3-уровень в `integration/go` (`TestFilesS3*`) по умолчанию проверяется на встроенном
   фейковом S3; с `BUFFER_IT_MINIO=1` — на настоящем MinIO (`BUFFER_IT_MINIO_ENDPOINT` +
   `BUFFER_IT_MINIO_ACCESS_KEY`/`_SECRET_KEY`, либо локальный бинарник `minio` из `PATH` или
   `BUFFER_IT_MINIO_BIN`, который тест запускает сам).
5. **Нагрузочный smoke**: 200 подписчиков в одном неймспейсе, p95 доставки события < 200 мс
   на локальном стенде.

---

## 11. План выполнения по агентам

```
Этап 0 ──► Этап 1 (Proto-агент) ──► Этап 2: ┌─ Агент «Сервер» ─┐ ──► Этап 3 (интеграция) ──► Этап 4
                                             └─ Агент «Клиент» ─┘
```

### Этап 0. Каркас (1 агент, ~0.5 дня)
- [x] Структура каталогов (§9), `Makefile`, `buf.yaml`, `buf.gen.yaml`, `.editorconfig`.
- [x] `go mod init`, `flutter create --platforms=macos,windows,linux,android,ios client/app`,
      `dart create -t package client/packages/buffer_core`.
- [x] CI: `buf lint`, `golangci-lint`, `go test -race`, `dart analyze`, `flutter test`
      (`.github/workflows/ci.yml`; ещё не прогонялся в GitHub).
- [x] План (этот README) и дизайн (`design/`).

### Этап 1. Контракт — Proto-агент (один, последовательно, ~1 день)
Выход этапа — **замороженный контракт**, после которого изменения только через согласование.
- [x] Все `.proto` из §5 с комментариями к каждому полю, `errors.proto` с enum причин
      (сводка семантики — [CONTRACT.md](CONTRACT.md)).
- [x] `spec/crypto.md`: байтовые форматы, строки `info` HKDF, порядок полей AAD, кодировки.
- [x] `server/pkg/e2e` — эталонная реализация криптографии на Go + генератор
      `testvectors/*.json` (argon2id, hkdf, device_proof, envelope, clip STREAM, негативные).
- [x] Генерация (`make proto`, protoc напрямую; `buf generate` эквивалентен) → Go-код в
      `server/gen`, Dart-код в `client/packages/buffer_core/lib/src/gen`.
- [ ] `buf lint` зелёный, тег `contract-v1` (buf локально не установлен, репозиторий пока не
      git — выполнить в CI / при инициализации git).

### Этап 2. Параллельная разработка — два агента (~4–6 дней)
Оба агента работают строго по TDD: **сначала юнит-тест, потом код**. Каждый PR — зелёный CI.
Контракт не меняют; если нужно — пишут предложение в `proto/CHANGES.md` и ждут решения.

**Агент «Сервер»** (`server/`, в отдельном worktree):
1. [x] `passhash`, `config` (строгий JSON, автохэширование, watcher), `bootstrap`, команды
       `hash-password`, `check-config`, `healthcheck` — тесты → код.
2. [x] `store` (contract-тесты → memory → bolt).
3. [x] `token` (JWT Ed25519, refresh-семьи, ротация, reuse detection).
4. [x] `auth` (verifier, фиктивная соль, rate limit).
5. [x] `hub` (pub/sub, seq, resume, presence, heartbeat).
6. [x] Сервисы `AuthService`, `KeyService`, `ClipService`, `EventService` через `bufconn`.
7. [x] Интерсепторы, TLS (self-signed / acme / files), gRPC health, graceful shutdown,
       стартовый лог со ссылками подключения.
8. [ ] `pkg/testclient`, `Dockerfile`, `docker-compose.yml`, `config.example.json`,
       `config.schema.json`, goreleaser. (Готово всё, кроме goreleaser.)

**Агент «Клиент»** (`client/`, в отдельном worktree):
1. [ ] `buffer_core/crypto` против `testvectors`.
2. [ ] `AuthManager`, `KeyManager`, `SyncEngine`, `NamespaceRepository` с моками gRPC.
3. [ ] Тема и токены из `design/DESIGN.md`, библиотека компонентов + golden-тесты.
4. [ ] Экраны по макетам `design/mockups.html` (compact + expanded), виджет-тесты состояний.
5. [ ] Платформенный слой: буфер (текст+картинки), watcher, хоткеи, трей, уведомления,
       share-sheet на мобильных.
6. [ ] Локализация ru/en, доступность (семантика, размеры тап-зон ≥ 48 dp, контраст AA).

### Этап 3. Интеграция (оба агента + координатор, ~2 дня)
- [x] Сценарии §10.3 (Go e2e → Dart interop → Flutter integration_test):
  - [x] Go e2e + нагрузочный smoke (`integration/go`, `make it`), Docker smoke (`make it-docker`).
  - [x] Dart ⇄ Go interop (`client/packages/buffer_core/test/integration`, `make it-dart`): ссылка
        подключения с пином, неверный пароль, несовпадение пина, первое устройство создаёт эпоху,
        второе Dart-устройство и Go-устройство (`integration/go/cmd/goclient`) получают ключ
        конвертом, текст и картинки в обе стороны, живые события, отзыв → ротация, смена пароля в
        `config.json` → `needsPassword` → повторный вход, истечение access-токена (TTL 1 мин) →
        refresh, перезапуск приложения, удаление неймспейса.
  - [x] Flutter integration_test на macOS (`client/app/integration_test`, `make it-app` →
        `tool/run_integration.sh`: сервер стартует вне песочницы, ссылки через `--dart-define`):
        приветствие → ссылка → пароль → пустой дом, «Вставить» из системного буфера → пир,
        пир → «Скопировать» → системный буфер, переключение неймспейса.
  - [ ] Flutter integration_test на Windows, Linux и Android-эмуляторе (сценарий тот же;
        `make it-app IT_DEVICE=…`; для Android нужен сервер, доступный с эмулятора).
- [ ] Прогон матрицы CI (Linux/macOS/Windows + Android-эмулятор) — джобы `integration-dart`,
      `integration-app-macos` добавлены в `.github/workflows/ci.yml`, в GitHub ещё не запускались.
- [ ] Исправление расхождений; любые правки контракта — через Proto-агента с `buf breaking`.

### Этап «Файлы» (лента файлов, контракт v1.1)
Контракт готов: `files.proto`, события/ошибки/лимиты, spec/crypto.md §13, CONTRACT.md §11,
`server/pkg/e2e` (`file.go`, `filename.go`), `testvectors/file.json`, ключи конфига.

**Сервер:**
- [x] Лимиты `max_file_mb`, `file_ttl_hours`, `files_quota_mb` в конфиге (парсинг, схема, пример).
- [x] Интерфейс blob-хранилища + реализация на файловой системе (`/data/files/<ns>/<file_id>`,
      временная область, атомарный commit, чтение с чанка, удаление, уборка сирот при старте).
- [x] Метаданные файлов в store (memory + bolt), учёт квоты с резервированием на время загрузки
      (резервы — в памяти сервиса: после рестарта незавершённых загрузок нет).
- [x] `FileService`: `Upload` (валидация заголовка/меты/чанков, лимиты, квота, таймаут 60 с),
      `ListFiles` (страницы), `Download` (`from_chunk`, потоково), `DeleteFile`; события
      `FileAdded`/`FileDeleted`.
- [x] TTL-janitor (`FileDeleted{TTL}`), очистка при удалении неймспейса, заполнение
      `ServerLimits.max_file_bytes/file_ttl_seconds/files_quota_bytes` (только когда сервис готов).
- [x] Тесты через `bufconn`: лимиты, квота при параллельных загрузках, обрыв загрузки ничего не
      оставляет, докачка, TTL, права, `pkg/testclient` поддерживает файлы.

**Клиент:**
- [x] `buffer_core/crypto`: файловый STREAM, мета, докачка, `SanitizeFileName`,
      `FileNameWithSuffix` — против `testvectors/file.json` (`file_crypto.dart`).
- [x] `FileRepository`/`FileTransferManager` (реализовано как `FilesEngine`, фасад
      `BufferClient.files`, фейк `FakeBufferFiles`): загрузка из потока файла (без чтения
      целиком), скачивание во временный файл, докачка (в т.ч. после перезапуска), очередь и
      прогресс, обработка `FileAdded`/`FileDeleted`, resync ленты.
- [x] Досылка конвертов старых эпох, на которые ссылаются живые файлы/клипы; «Нет ключа» →
      `RequestKey{epoch}`.
- [x] UI по макетам: лента файлов, выбор файла, drag&drop на ПК, «Сохранить как…», папка по
      умолчанию в настройках, ошибки размера/квоты, «удалится через N дн.» (S15–S19, 5 вкладок,
      бейдж новых файлов; см. `client/app/UI_ARCHITECTURE.md`).
- [x] Платформы: Share-sheet «Поделиться» на Android (intent `SEND`/`SEND_MULTIPLE`), «Загрузки»
      (Android `Download/Buffer` прямым путём, SAF для «Скачать в…», iOS Documents), entitlements macOS.
- [ ] iOS Share Extension (отдельный target + App Group), Android foreground-service с прогрессом
      передач, security-scoped bookmark для своей папки загрузок на macOS.

**Интеграция:**
- [x] Go e2e: загрузка/список/скачивание/удаление, квота, докачка после обрыва (50 МБ, с
      рестартом сервера), `goclient` — команды `upload_file`/`list_files`/`wait_file`/
      `download_file`/`delete_file`. TTL — только unit-тестами с fake clock
      (минимум `file_ttl_hours` = 1 ч).
- [ ] Dart ⇄ Go interop: файл в обе стороны, расшифровка меты, докачка, ротация эпохи →
      старый файл читается; новое устройство получает ключ старой эпохи.
- [ ] Flutter integration_test: выбор/drag&drop файла → пир скачивает в папку по умолчанию.

### Этап 4. Выпуск (~1 день)
- [ ] Сборки: `.dmg` (macOS, подпись/нотаризация — вручную), `.msix`/installer (Windows),
      `.AppImage`/`.deb` (Linux), `.apk`/`.aab`, iOS через TestFlight.
- [ ] Публикация образа `ghcr.io/<owner>/buffer-server` (linux/amd64 + arm64), чтобы
      `docker compose up` не собирал образ локально.
- [ ] Документация пользователя и оператора: развёртывание сервера, пароли, TLS, бэкап.

---

## 12. Definition of Done

- Все RPC из контракта реализованы на сервере и используются клиентом.
- Сервер не хранит и не логирует ни одного открытого клипа, пароля или токена (проверено тестом).
- Сервер поднимается с нуля за ≤ 3 команды: `cp config.example.json config.json`, правка
  списка неймспейсов, `docker compose up -d`. Других файлов и ручной генерации ключей не нужно.
- Покрытие: сервер ≥ 85 %, `buffer_core` ≥ 90 %, golden-тесты на все экраны.
- Интеграционные сценарии §10.3 зелёные в CI на трёх десктопных ОС и Android.
- Текст и изображения до 20 МБ доходят между macOS ⇄ Windows ⇄ Android ⇄ iOS.
- `Ctrl/Cmd+C` на одном ПК → `Ctrl/Cmd+V` на другом работает без открытия окна приложения.
- Вёрстка совпадает с макетами (`design/`) в светлой и тёмной темах, на телефоне и на ПК.

---

## 13. Риски и открытые вопросы

| Вопрос | Предложение по умолчанию |
|---|---|
| Никого нет онлайн, когда входит новое устройство | Экран «Ожидание ключа»; конверт придёт, когда появится любой участник. |
| Раскрытие типа клипа серверу | По умолчанию `kind`/`mime` открыты; флаг `hide_metadata` в будущем (тип внутри шифротекста, размер паддится). |
| Открытый пароль в `config.json` до первого запуска | Сервер сразу заменяет его хэшем; для важных неймспейсов — `hash-password` (§6.2). |
| Argon2id на слабых телефонах | Параметры задаёт сервер; бенчмарк на старте, предупреждение, если > 3 с. |
| Linux Wayland ограничивает доступ к буферу | Поддержка best-effort; X11 — полная. |
| Ограничения iOS | Только ручные кнопки, Share Extension, Shortcuts-интеграция — фаза 2. |
| Несколько форматов в буфере (текст + картинка) | Отправляем изображение, если есть; настройка «предпочитать текст». |
| Подпись клипов конкретным устройством | Все участники знают `K_ns`, поэтому авторство не криптографическое; Ed25519-подпись клипа — возможное улучшение. |
