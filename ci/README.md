# CI на сервере (self-hosted GitHub Actions runner)

Linux-джобы `ci.yml` и `release.yml` (Android, Linux) выполняются на своём раннере
на хосте Buffer: минуты GitHub Actions на self-hosted раннеры не расходуются.
macOS и Windows — только вручную: `ci-hosted.yml`, `release.yml` с `windows: true`.

* Четыре раннера (`buffer-ci`, `buffer-ci-2..4`) — до четырёх джобов одновременно.
* `runner*` — официальный образ `actions-runner` + тулчейн Linux/Flutter и Docker CLI.
* `dind*` — у каждого раннера свой Docker-in-Docker для `docker-smoke` и MinIO-тестов:
  контейнеры джобов живут в нём, а не в Docker хоста, поэтому CI не может задеть
  продакшн, а параллельные джобы не делят порты. Раннер делит с ним сетевое
  пространство (`localhost` = опубликованные порты тестов).
* Лимиты на каждую пару: `CI_CPUS` (по умолчанию 4), `CI_MEMORY` (6g, раннер) и
  `CI_DIND_MEMORY` (2g) в `ci/.env`; вес CPU понижен (`cpu_shares: 256`) — при нехватке
  процессора приоритет у продакшна.
* Кэши (Flutter/Go, pub, кэш сборки Go) — в томах, у каждого раннера свои (общие ломаются,
  когда параллельный джоб восстанавливает кэш поверх работающего тулчейна); между запусками
  сохраняются. Android SDK и Gradle (~10 ГБ) — только у `buffer-ci` (метка `android`, на нём
  идёт Android-сборка `release.yml`).
* Диск: все тома лежат на корневом разделе хоста. После каждого джоба `runner/job-completed.sh`
  чистит dind своего раннера (образы и контейнеры старше суток, кэш сборки до 3 ГБ); если
  свободно меньше `CI_MIN_FREE_GB` (15 ГБ) — весь dind, кэши сборки Gradle и Go.

Первый запуск (регистрационный токен действует час и нужен один раз; дальше раннер
хранит свою учётку в томе `state`):

```bash
cd ci
gh api -X POST repos/DesCaldnd/RemoteBuffer/actions/runners/registration-token --jq .token > runner-token
sudo docker compose up -d --build
sudo docker compose logs -f            # у каждого раннера «Listening for Jobs»
: > runner-token                       # токен больше не нужен
```

Регистрационный токен действует на все четыре раннера (если запустить их в течение часа).
Обновление образа: `sudo docker compose up -d --build`. Перерегистрация раннера: удалить
его том `buffer-ci_state[-N]` и повторить первый запуск.
