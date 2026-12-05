# OxwaldBuffer в K3s

В пространстве `oxwaldbuffer` работают сервер, отдельный StatefulSet PostgreSQL и отдельное S3-совместимое хранилище MinIO. PostgreSQL хранит метаданные и очередь уведомлений. MinIO хранит зашифрованные файлы, а том `oxwaldbuffer-staging` сохраняет частичные загрузки при замене пода. Сервер работает в одной реплике. Для нескольких реплик понадобится общая координация загрузок, квот и событий.

Перед начальной установкой создайте пространство `oxwaldbuffer` и секреты:

| Секрет | Ключи |
| --- | --- |
| `oxwaldbuffer-database` | `password` и `dsn` для пользователя и базы `oxwaldbuffer` на `postgres.oxwaldbuffer.svc.cluster.local:5432` |
| `oxwaldbuffer-objects` | `access-key` и `secret-key` для выделенного экземпляра MinIO |
| `oxwaldbuffer-fcm` | `service-account.json` с правом Firebase Cloud Messaging HTTP v1 в проекте Android-приложения |

Сертификат `oxwald-tls` для `oxwald.ru` выпускает и обновляет Cert Manager через действующий `ClusterIssuer` `letsencrypt-prod`.

Выполните `kubectl apply -k deploy/k3s` для начальной установки. При замене работающего сервера примените `IngressRoute` после проверки готовности новой реплики. Для последующих изменений манифестов подставляйте текущий digest образа вместо образа `bootstrap` перед применением.

Кластерный CronJob `oxwaldbuffer-release-deployer` проверяет серверный манифест и контрольные суммы последнего стабильного GitHub Release, обновляет Deployment до точного digest и проверяет готовность новой реплики. У задания есть короткоживущий токен K3s с доступом только к этому Deployment. При ошибке готовности задание возвращает предыдущий релизный образ, если он был настроен. GitHub Actions сверяет версию, исходный коммит и digest через публичный статус и передаёт подписанные сведения о клиентских пакетах в OxwaldPass.

Клиент подключается по TLS к `oxwald.ru:443`. Traefik передаёт gRPC по внутреннему h2c на пути `/buffer.v1.*`. Статус доступен по `https://oxwald.ru/buffer/status`.
