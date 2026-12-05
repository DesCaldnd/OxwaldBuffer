# OxwaldBuffer в K3s

В пространстве `oxwaldbuffer` работают сервер, отдельный StatefulSet PostgreSQL и отдельное S3-совместимое хранилище MinIO. PostgreSQL хранит метаданные и очередь уведомлений. MinIO хранит зашифрованные файлы, а том `oxwaldbuffer-staging` сохраняет частичные загрузки при замене пода. Сервер работает в одной реплике. Для нескольких реплик понадобится общая координация загрузок, квот и событий.

Перед начальной установкой создайте пространство `oxwaldbuffer` и секреты:

| Секрет | Ключи |
| --- | --- |
| `oxwaldbuffer-database` | `password` и `dsn` для пользователя и базы `oxwaldbuffer` на `postgres.oxwaldbuffer.svc.cluster.local:5432` |
| `oxwaldbuffer-objects` | `access-key` и `secret-key` для выделенного экземпляра MinIO |
| `oxwaldbuffer-fcm` | `service-account.json` с правом Firebase Cloud Messaging HTTP v1 в проекте Android-приложения |

Сертификат `oxwald-tls` для `oxwald.ru` выпускает и обновляет Cert Manager через действующий `ClusterIssuer` `letsencrypt-prod`.

Выполните `kubectl apply -k deploy/k3s` для начальной установки. При замене работающего сервера примените `IngressRoute` после проверки готовности новой реплики. Для последующих изменений манифестов подставляйте текущий digest образа вместо образа `bootstrap` перед применением. Обычный релиз меняет только серверный образ через `deploy.sh` и ждёт готовности новой реплики. При ошибке готовности скрипт восстанавливает предыдущий digest, если он был настроен.

Клиент подключается по TLS к `oxwald.ru:443`. Traefik передаёт gRPC по внутреннему h2c на пути `/buffer.v1.*`. Статус доступен по `https://oxwald.ru/buffer/status`.
