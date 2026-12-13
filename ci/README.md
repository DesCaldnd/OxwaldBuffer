# CI и релизы OxwaldBuffer

## Проверки PR

Обязательная проверка `OxwaldBuffer CI` ждёт проверки контракта, Go-сервера,
PostgreSQL, Docker/MinIO, клиента с межпроцессными тестами и сборку Android debug APK. Linux-задания PR
владельца из веток основного репозитория выполняются в одноразовых подах
`oxwaldbuffer-public-k3s`. Docker/MinIO и PR из форков используют GitHub-hosted
Ubuntu. Ручной workflow `ci-hosted` проверяет Windows и macOS.

Два [ruleset](../.github/rulesets) применяются одновременно. Первый ограничивает
обновление `main` владельцем, второй требует PR и зелёный статус на актуальном
коммите, запрещает force push и удаление ветки. У второго правила нет исключений.
В настройках Actions установите права токена только для чтения и подтверждение
запуска для всех внешних участников. Проверяйте изменения в workflow до
подтверждения запуска внешнего PR.
Разрешены GitHub-owned Actions и сторонние Actions по commit SHA, указанным
в workflow. При замене сторонней Action обновите разрешённый SHA в настройках
репозитория.

## Раннеры в K3s

Установите ARC scale set chart версии контроллера `0.15.1` в `arc-runners`
с файлом [public-values.yaml](arc/public-values.yaml). Раннер получает задания
только для `DesCaldnd/OxwaldBuffer`. Укажите существующий регистрационный Secret
`gh-oxwald-k3s` с GitHub App, установленным на этом репозитории,
или отдельным repo-scoped токеном. Регистрационный Secret читает контроллер,
подам заданий он не монтируется. После завершения заданий поды удаляются.

Для публичного раннера используется образ [Dockerfile](arc/Dockerfile) для
Linux amd64 с C-компилятором для Go `-race`, системными библиотеками
Flutter-тестов и инструментами Android. Образ закреплён по digest в Helm values
и импортирован в containerd узла. При добавлении узла импортируйте тот же
digest на него или обеспечьте скачивание этого образа из реестра.

Политика [runner-network.yaml](arc/runner-network.yaml) допускает DNS и
публичный HTTPS. Поды раннера работают без Kubernetes ServiceAccount token,
Docker socket и общей рабочей директории. Поды получают SDK из одного
root-owned каталога `/opt/oxwald-ci/android-sdk/buffer-api31-36-ndk28.2.13676358-r2`
в режиме рекурсивного чтения. SDK включает API 31 и 33–36, Build Tools 30.0.3,
33.0.1, 34.0.0, 35.0.0 и 36.0.0, NDK 28.2.13676358 и CMake 3.22.1.
AGP 8.11.1 использует Build Tools 35.0.0. Подключённые Flutter-плагины
объявляют более ранние версии AGP со своими версиями Build Tools по
умолчанию. Подпись релизного APK проверяется Build Tools 36.0.0.
Обе Android-задачи проверяют наличие этих компонентов перед сборкой. Для
внешних PR недостающие компоненты устанавливаются на GitHub-hosted машине.
Flutter установлен в workflow.

## Стабильный выпуск

Изменение версии в `client/app/pubspec.yaml` или `server/VERSION` на `main`
запускает `Release`. Владелец также может запустить workflow вручную из `main`.
Укажите одинаковый стабильный SemVer в обоих файлах и увеличьте build number
приложения. Повторный запуск для опубликованной версии восстанавливает четыре
артефакта и манифест по GitHub Release, сверяет контрольные суммы и продолжает
деплой и регистрацию в OxwaldPass.

Настройте три GitHub Environment с доступом из `main` и одобрением владельцем.

| Environment | Значения |
|---|---|
| `android-release` | `ANDROID_KEYSTORE_BASE64`, `ANDROID_KEYSTORE_PASSWORD`, `ANDROID_KEY_ALIAS` и переменная `ANDROID_RELEASE_CERT_SHA256` с отпечатком текущего сертификата. |
| `production` | Одобрение публикации GitHub Release, по которому K3s выбирает новый образ. |
| `pass-release` | `OXWALDBUFFER_RELEASE_ED25519_PEM` с закрытым ключом подписи SHA-256 артефактов. В OxwaldPass хранится соответствующий открытый ключ. |

Кластерный [контроллер выпуска](../deploy/k3s/release-autodeploy.yaml) проверяет
`SHA256SUMS`, digest GitHub-артефактов и исходный commit перед сменой образа.
Его краткоживущий токен существует в K3s и даёт только `get` и `patch` для
`deployment/oxwaldbuffer`.

GitHub Release включает подписанный Android APK, Windows x64 установщик, Linux
x64 tar.gz, macOS arm64 ZIP с установочным DMG, `server-image.json`, `SOURCE_COMMIT` и `SHA256SUMS`.
Kubernetes использует `image@sha256:…` из проверенного манифеста. Обеспечьте
доступ к пакету GHCR для K3s. После подтверждения версии, commit и digest по
`/buffer/status` workflow регистрирует те же публичные артефакты в OxwaldPass
через GitHub Actions OIDC с GitHub-hosted runner.
