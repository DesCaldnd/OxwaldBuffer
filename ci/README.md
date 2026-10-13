# CI на сервере (self-hosted GitHub Actions runner)

Linux-джобы `ci.yml` и `release.yml` (Android, Linux) выполняются на своём раннере
на хосте Buffer: минуты GitHub Actions на self-hosted раннеры не расходуются.
macOS и Windows — только вручную: `ci-hosted.yml`, `release.yml` с `windows: true`.

* `runner` — официальный образ `actions-runner` + тулчейн Linux/Flutter и Docker CLI.
* `dind` — Docker-in-Docker для `docker-smoke` и MinIO-тестов: контейнеры джобов живут
  в нём, а не в Docker хоста, поэтому CI не может задеть продакшн. Раннер делит с ним
  сетевое пространство (`localhost` = опубликованные порты тестов).
* Лимиты: `CI_CPUS` (по умолчанию 6) и `CI_MEMORY` (12g) в `ci/.env`.
* Кэши (Flutter/Go/Android SDK, pub, Gradle) — в томах, между запусками сохраняются.

Первый запуск (регистрационный токен действует час и нужен один раз; дальше раннер
хранит свою учётку в томе `state`):

```bash
cd ci
gh api -X POST repos/DesCaldnd/RemoteBuffer/actions/runners/registration-token --jq .token > runner-token
sudo docker compose up -d --build
sudo docker compose logs -f runner     # «Listening for Jobs»
: > runner-token                       # токен больше не нужен
```

Обновление образа раннера: `sudo docker compose up -d --build`. Перерегистрация:
удалить том `buffer-ci_state` и повторить первый запуск.
