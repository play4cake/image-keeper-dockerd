<p align="center"><img src="docs/banner.png" alt="image-keeper-dockerd" width="100%"></p>

<p align="center"><a href="#english">🇬🇧 English</a> · <a href="#russian">🇷🇺 Русский</a></p>

<p align="center">
  <a href="https://github.com/play4cake/image-keeper-dockerd/releases"><img src="https://img.shields.io/github/v/release/play4cake/image-keeper-dockerd?style=flat-square&amp;color=7cc4ff&amp;labelColor=231b4a" alt="Release"></a>
  <a href="https://github.com/play4cake/image-keeper-dockerd/actions/workflows/ci.yml"><img src="https://img.shields.io/github/actions/workflow/status/play4cake/image-keeper-dockerd/ci.yml?branch=main&amp;label=CI&amp;style=flat-square&amp;labelColor=231b4a" alt="CI"></a>
  <a href="LICENSE"><img src="https://img.shields.io/github/license/play4cake/image-keeper-dockerd?style=flat-square&amp;color=a99be0&amp;labelColor=231b4a" alt="License: MIT"></a>
  <img src="docs/badges/docker-compose.svg" alt="Docker Engine with the compose plugin">
  <img src="docs/badges/systemd-timer.svg" alt="Restore by a systemd timer">
  <img src="docs/badges/telegram.svg" alt="Telegram alerts">
  <img src="docs/badges/prometheus.svg" alt="Prometheus metrics">
  <img src="docs/badges/python-bash.svg" alt="Python 3.13 service, bash 5 host script">
</p>

<a id="contents"></a>

## 📖 Contents · Содержание

| 🇬🇧 English | 🇷🇺 Русский |
| --- | --- |
| [🧊 image-keeper-dockerd](#english) | [🧊 image-keeper-dockerd](#russian) |
| [⚙️ How it works](#en-how) | [⚙️ Как работает](#ru-how) |
| [🔔 Messages](#en-messages) | [🔔 Сообщения](#ru-messages) |
| [📈 Health and metrics](#en-metrics) | [📈 Проверка и метрики](#ru-metrics) |
| [📦 What you need](#en-need) | [📦 Что нужно](#ru-need) |
| [🚀 Install](#en-install) | [🚀 Установка](#ru-install) |
| [🧩 Other ways to run it](#en-other) | [🧩 Другие способы запуска](#ru-other) |
| [🛠️ Settings](#en-settings) | [🛠️ Настройки](#ru-settings) |
| [⌨️ Commands](#en-commands) | [⌨️ Команды](#ru-commands) |
| [🔒 Safety](#en-safety) | [🔒 Безопасность](#ru-safety) |
| [🧪 Tests](#en-tests) | [🧪 Тесты](#ru-tests) |
| [🧹 Update and remove](#en-remove) | [🧹 Обновить и удалить](#ru-remove) |
| [❓ Problems](#en-problems) | [❓ Если что-то не так](#ru-problems) |
| [📄 License](#en-license) | [📄 Лицензия](#ru-license) |

<a id="english"></a>

# 🧊 image-keeper-dockerd

Your compose file uses an image you built on the host, `image: localhost/web:1.2`. One day the image is gone: `docker image prune -a`, `docker system prune -a`, a cleanup script, a rebuild under the same tag. The next `docker compose up` tries to pull `localhost/web` from a registry, fails, and the service stays down.

image-keeper-dockerd keeps a copy of every such image on disk and loads it back when it is gone: within a minute, and right before a compose project starts if you want. No registry and no network are needed. It tells you in Telegram when something goes wrong, and Prometheus can read its metrics.

It is the Docker Engine version of [image-keeper](https://github.com/play4cake/image-keeper), which does the same for Podman Quadlet.

<a id="en-how"></a>
## ⚙️ How it works

A small service in a container saves the copies (it reads Docker through its own proxy), and a script on the host loads them back.

<p align="center"><img src="docs/how-it-works.png" alt="How it works: compose files, containers and KEEP_IMAGES name the images, the service saves copies through its read-only proxy, the host script loads a lost image back" width="100%"></p>

```
 /opt/**/compose.yaml   image: localhost/web:2.1      running and stopped containers      KEEP_IMAGES
              │ (read only)                                   │                                │
              ▼                                               ▼                                ▼
 ┌──────────────────────────────┐  GET only   ┌───────────────┐
 │ image-keeper-dockerd         │ ──────────▶ │ its proxy     │ ──▶ docker.sock
 │ every minute: save the       │ (unix socket└───────────────┘
 │ copies that changed          │  in a volume)  no network
 │                              │ ──▶ Telegram, /metrics
 └──────────────┬───────────────┘
                ▼
 /var/lib/image-keeper-dockerd/localhost_web_2.1.tar.zst + .name + .id
                ▲
                │ unpack, check the name, docker load        (only if the image is gone)
 image-keeper-dockerd ensure --all      systemd timer: at boot and every minute
 image-keeper-dockerd ensure --compose  ExecStartPre= of a compose unit (optional)
```

- **Which images.** The service keeps an image if it matches `KEEP_REGEX` (by default `^localhost/`) and something needs it: an `image:` line in a compose file under `COMPOSE_ROOT` (`/opt` by default, three levels deep), a container (running or stopped), or `KEEP_IMAGES`.
  - Every minute it asks Docker for the list of images. Each kept image with a new ID is saved again: `docker save` through the API, `zstd`, then an atomic rename.
  - Copies of images that nothing needs any more are removed. If nothing is found at all, nothing is removed: that more likely means the folder is being rewritten right now. If a compose file or a folder can't be read, the copies of the images it named stay.
- **The proxy** is a second container from the same image.
  - It has no network at all and listens on a unix socket in a volume that only the service mounts.
  - It passes on five `GET` requests: the list of images, the list of containers (`containers/json?all=1`), `save` of one image, `_ping` and `version`. Everything else gets 403 and never reaches Docker: the service can't start, stop, delete or inspect anything.
- **The host script** `image-keeper-dockerd ensure --all` runs from a systemd timer 30 seconds after boot and then every minute.
  - If every image is there, it does nothing. If one is gone, it unpacks the copy into a folder only root can open, checks that the archive holds exactly that one image under that name, and runs `docker load`.
  - It does not need the service: it works when the containers are down, and it brings back the image of the service itself.
- **Before a project starts** (optional): `ensure --compose /opt/myapp` loads the images of one compose project, for `ExecStartPre=` of a unit that runs `docker compose up`. An example unit is in `deploy/systemd/docker-compose@.service`.

<a id="en-messages"></a>
## 🔔 Messages

Only when something is wrong or was fixed. Without Telegram settings it only writes to the log.

| Message | From | Sound |
|---|---|---|
| ♻️ an image was missing and was loaded from the copy | host script | 🔊 |
| ❌ an image is missing and there is no copy (or it did not load) | host script | 🔊 |
| ⚠️ a copy could not be saved | service | 🔊 |
| ⚠️ an image is needed, but it is gone and there is no copy | service | 🔊 |
| ⚠️ low disk space: no new copies until there is `MIN_FREE_MB` free | service | 🔊 |
| ⚠️ the Docker API has not answered for `API_ALERT_MINUTES` | service | 🔊 |
| ✅ the same problem is over | both | silent |

A warning comes once and again every `ALERT_REPEAT_HOURS` (24) while it is still true. If Telegram can't be reached (at boot, for example), the message waits on disk and is sent a minute later, marked ⏳.

<p align="center"><img src="docs/messages-en.png" alt="Telegram chat: an image loaded from the copy, a missing image without a copy sent late, low disk space and its quiet end" width="80%"><br><sub>Example messages: 🔊 with sound, 🔕 silent. The second one waited for the network, so it has the ⏳ line.</sub></p>

<a id="en-metrics"></a>
## 📈 Health and metrics

The service answers on port `9890` of its container. The port is not published: the host can open it on the container address, or uncomment `ports:` in `compose.yaml` to get `127.0.0.1:9890`. It gives counts and image names, no secrets.

- `/health`: `200` while the Docker API answers and the loop is alive, else `503`. The container healthcheck uses it.
- `/metrics`: Prometheus text format.

| Metric | Meaning |
|---|---|
| `image_keeper_up` | 1 if the last list of images came from the API |
| `image_keeper_images` | images that are needed (and match `KEEP_REGEX`) |
| `image_keeper_image_protected{image}` | 1 if the copy matches the image now, or the image is gone but its copy exists |
| `image_keeper_image_present{image}` | 1 if the image is in Docker |
| `image_keeper_copy_bytes{image}`, `image_keeper_copy_timestamp_seconds{image}` | size and time of the copy |
| `image_keeper_saves_total`, `image_keeper_save_errors_total` | saved copies and failures since the start |
| `image_keeper_last_pass_timestamp_seconds`, `image_keeper_last_pass_duration_seconds` | the last pass |
| `image_keeper_disk_free_bytes` | free space for the copies |
| `image_keeper_alerts_active`, `image_keeper_outbox_messages` | open warnings, messages that wait |
| `image_keeper_telegram_sent_total`, `image_keeper_telegram_failed_total` | Telegram |

To look at the metrics from inside the container:

```sh
docker exec image-keeper-dockerd wget -qO- 127.0.0.1:9890/metrics
```

<p align="center"><img src="docs/terminal-service.png" alt="Terminal: the log of the service with saved copies, the report of the once command and the first lines of /metrics" width="90%"><br><sub>The service: its log, <code>once</code> and the beginning of <code>/metrics</code>. Example data.</sub></p>

<a id="en-need"></a>
## 📦 What you need

- Linux with systemd and Docker Engine with the compose plugin (`docker compose`). Rootful Docker: the host script runs `docker load` as root.
- bash 5, `zstd`, `curl`, `flock` (util-linux) on the host, for the host script. The installer adds what is missing with `dnf` or `apt`.
- Network for the first build: the image is built on your host from `python:3.13-alpine`. The proxy runs from the same image.
- Disk space for the copies: about the size of your local images, compressed.

Both Docker storages work: the classic one and the containerd image store (the default in Docker 29), whose `docker save` writes an OCI layout.

<a id="en-install"></a>
## 🚀 Install

If your compose files are under `/opt`:

```sh
git clone https://github.com/play4cake/image-keeper-dockerd.git
cd image-keeper-dockerd
sudo ./install.sh
```

If they are in another folder, for example `/srv`, run the last command like this:

```sh
sudo COMPOSE_ROOT=/srv ./install.sh
```

The installer builds the image (the tests run inside the build), starts the two containers as the compose project `image-keeper-dockerd` and waits until they are healthy, installs the host script to `/usr/local/sbin/` and turns on `image-keeper-dockerd-restore.timer`. Your other containers are not touched. The first copies are saved within a minute: `docker logs -f image-keeper-dockerd`.

Keep the folder: the compose project runs from it.

**Ready image.** Each release is also published to the GitHub Container Registry: `ghcr.io/play4cake/image-keeper-dockerd:<version>` (and `:latest`). No login is needed. The installer still builds its own copy from the source. To run the ready image with the same `compose.yaml` instead:

```sh
export IK_IMAGE=ghcr.io/play4cake/image-keeper-dockerd IK_TAG=1.0.2
sudo -E HOSTNAME=$(uname -n) docker compose -p image-keeper-dockerd pull
sudo -E HOSTNAME=$(uname -n) docker compose -p image-keeper-dockerd up -d --no-build
```

Then install the host script and the timer as in [Other ways to run it](#en-other).

**Signed image.** Since 1.0.1 every published image carries a signed build provenance attestation (SLSA): it proves that the image was built by this repository's release workflow from the tagged commit. Check it with GitHub CLI:

```sh
gh attestation verify oci://ghcr.io/play4cake/image-keeper-dockerd:1.0.2 \
  --repo play4cake/image-keeper-dockerd
```

The image digest is checked against the attestation.

**Telegram** is optional. If you already use [container-notify](https://github.com/play4cake/container-notify), image-keeper-dockerd takes the bot from `/etc/container-notify.env`. Otherwise put `TG_BOT_TOKEN` and `TG_CHAT_ID` into the settings file, run the installer again from the repository folder and send a test message:

```sh
sudo nano /etc/image-keeper-dockerd.env
sudo ./install.sh
sudo image-keeper-dockerd test
```

All lines of the settings file with explanations are in [`image-keeper-dockerd.env.example`](image-keeper-dockerd.env.example).

<a id="en-other"></a>
## 🧩 Other ways to run it

**Only the containers**, without the installer: copies are saved, but nothing loads them back until you add the host script and the timer.

```sh
sudo HOSTNAME=$(uname -n) COMPOSE_ROOT=/opt docker compose up -d --build
sudo install -m 755 host/image-keeper-dockerd /usr/local/sbin/
sudo install -m 644 deploy/systemd/image-keeper-dockerd-restore.{service,timer} /etc/systemd/system/
sudo systemctl daemon-reload && sudo systemctl enable --now image-keeper-dockerd-restore.timer
```

**A compose project as a systemd unit**, with its images loaded back right before it starts:

```sh
sudo install -m 644 deploy/systemd/docker-compose@.service /etc/systemd/system/
sudo systemctl daemon-reload && sudo systemctl enable --now docker-compose@myapp
```

The name after `@` is the folder of the project: `docker-compose@myapp` starts `/opt/myapp/compose.yaml`.

**In your own unit**: `ExecStartPre=-/usr/local/sbin/image-keeper-dockerd ensure localhost/web:2.1` (the `-` means a failure never blocks the start). A big image takes time to load: give the unit enough `TimeoutStartSec`.

<a id="en-settings"></a>
## 🛠️ Settings

`/etc/image-keeper-dockerd.env` (`600`, root), read on top of `/etc/container-notify.env` if that exists. The container and the host script read the same files. All settings are optional:

| Setting | Default | Meaning |
|---|---|---|
| `TG_BOT_TOKEN`, `TG_CHAT_ID` | — | Telegram bot and chat; without them no messages |
| `TG_THREAD_ID`, `TG_API_URL` | — | a topic in a group; your own Bot API server |
| `HOST_LABEL` | host name | the signature under every message |
| `UI_LANG` | `en` | `en` or `ru` |
| `KEEP_REGEX` | `^localhost/` | which images to keep; a simple ERE: the host script (bash) and the service (Python) both read it |
| `KEEP_IMAGES` | — | images to keep even when no compose file and no container names them, comma separated |
| `POLL_SECONDS` | `60` | how often the service looks at the list of images |
| `ZSTD_LEVEL` | `3` | 1 fast and bigger … 19 slow and smaller |
| `MIN_FREE_MB` | `1024` | less free space: no new copies, one warning; `0` = no check |
| `ALERT_REPEAT_HOURS` | `24` | repeat a warning that is still true; `0` = never |
| `API_ALERT_MINUTES` | `10` | warn if the Docker API does not answer this long |
| `SAVE_TIMEOUT` | `1800` | seconds for one copy |
| `LOCK_WAIT` | `80` | the host script: seconds a run waits while another run loads the same image |
| `LOG_FILE_KB`, `LOG_FILES` | `1024`, `3` | the log file in `/var/lib/image-keeper-dockerd/logs`: size and old files; `0` = no file |

`COMPOSE_ROOT` is not a setting in this file: it is the folder mounted into the container, given to `install.sh` or `docker compose`. If yours is not `/opt`, pass it again in every such command.

After a change, run `sudo ./install.sh` again from the repository folder: it recreates the containers with the same version, time zone and host name. With the ready image, repeat its commands from [Install](#en-install) instead. The host script reads the files at every run.

Write plain `KEY=value` lines: no commands, no `$variables` and no comment after a value (Docker would take it as a part of the value). The host script takes only the keys above and never runs the file.

Not covered: images pinned by digest (`name@sha256:…`, there is no tag to load them back under) and `image:` values with variables (`${TAG}`): name those in `KEEP_IMAGES`.

<a id="en-commands"></a>
## ⌨️ Commands

On the host:

```sh
sudo image-keeper-dockerd status
sudo image-keeper-dockerd ensure --all
sudo image-keeper-dockerd ensure --compose /opt/web
sudo image-keeper-dockerd ensure localhost/web:2.1
sudo image-keeper-dockerd test
```

- `status`: every copy and its image; exit code 1 if a copy is older than its image.
- `ensure --all`: what the timer runs.
- `ensure --compose /opt/web`: the images of one compose project.
- `ensure localhost/web:2.1`: only the images you name.
- `test`: a test message to Telegram from the host.

In the container:

```sh
sudo docker exec image-keeper-dockerd python -m image_keeper once
sudo docker exec image-keeper-dockerd python -m image_keeper send-test
```

- `once`: one pass now, with a short report.
- `send-test`: a test message from the container.

Logs:

```sh
docker logs image-keeper-dockerd
journalctl -t image-keeper-dockerd
```

- `docker logs`: what the service did.
- `journalctl -t`: what the host script did.

<p align="center"><img src="docs/terminal-restore.svg" alt="Animated terminal: docker image prune removes an image, status shows it is gone, ensure --all loads it from the copy, status is fine again" width="90%"><br><sub>An image is pruned and loaded back by hand; the timer does the same within a minute. Example data. A still frame: <a href="docs/terminal-restore.png">terminal-restore.png</a>.</sub></p>

<a id="en-safety"></a>
## 🔒 Safety

- The service sees Docker only through its proxy, and only five `GET` requests: the list of images, the list of containers, `save` of one image, `_ping` and `version`. No `POST`, no `DELETE`, no inspect, no exec, no events. The proxy has no network; its socket is in a volume that only the service mounts, read only.
- Both containers are root inside, but with all capabilities dropped, `no-new-privileges`, a read-only root file system and memory and process limits. SELinux separation is off for both (`label=disable`): the proxy needs the Docker socket, and the service reads the compose folder without relabeling it. The service writes only to `/var/lib/image-keeper-dockerd`; the compose folder is mounted read only.
- The service can read every compose file under `COMPOSE_ROOT` (and whatever settings they hold), every image and the list of containers, and it can reach the internet for Telegram. If it were taken over, that is what could leak: keep the host and the image up to date.
- **Loading is done by root on the host, not by the container**: `docker load` can create any image, so the container never gets that right.
- The copies folder can be written by the service, so the host script does not trust a copy as it is. It unpacks it into a folder only root can open and loads it only if it holds exactly the expected image (and that matches `KEEP_REGEX`), under exactly that name: one `manifest.json`, one image, no extra tags, no links, nothing else.
- The settings files are read as plain `KEY=value` lines, nothing in them is run; a file not owned by root or writable by others is ignored. The bot token goes to `curl` through stdin and never into a log. Names in messages are HTML-escaped.
- A copy is the whole image. Keep `/var/lib/image-keeper-dockerd` (`700`, root) out of backups that other people can read.

More in [SECURITY.md](SECURITY.md).

<a id="en-tests"></a>
## 🧪 Tests

The service against a fake Docker API and a fake Bot API:

```sh
python3 -m unittest discover -s tests -v
```

The host script against a fake `docker`, no root needed:

```sh
bash tests/hook.sh
```

The whole thing with real Docker, only on a disposable VM:

```sh
sudo bash tests/real-docker.sh
```

The same unit tests run inside the image build: if they fail, there is no image. CI also runs ShellCheck, a secrets audit (`tools/audit.sh`), `systemd-analyze verify`, `docker compose config` and the whole chain on real Docker: `install.sh`, a copy saved through the proxy, the image removed and loaded back by the timer and by `ensure --compose`.

<a id="en-remove"></a>
## 🧹 Update and remove

Update: a new image is built, the containers are recreated only if something changed.

```sh
git pull && sudo ./install.sh
```

Remove the containers, the timer and the host script:

```sh
sudo ./install.sh --uninstall
```

`--uninstall` keeps the copies (`/var/lib/image-keeper-dockerd`), the settings and the image. Delete them by hand if you don't need them.

<a id="en-problems"></a>
## ❓ Problems

- **A container is unhealthy**: `docker logs image-keeper-dockerd-proxy`. Most often the proxy can't read `/var/run/docker.sock`.
- **An image is not kept**: does its name match `KEEP_REGEX`? Is it named in a compose file under `COMPOSE_ROOT` (not deeper than three levels, not in a hidden folder), in a container or in `KEEP_IMAGES`? `docker exec image-keeper-dockerd python -m image_keeper once` shows what it found.
- **No copy of a big image**: look for `could not save` in the log; raise `SAVE_TIMEOUT` or free some disk space.
- **No messages**: `sudo image-keeper-dockerd test`. If that works but the container can't send, the container has no way out to the internet.

<a id="en-license"></a>
## 📄 License

[MIT](LICENSE).

<p align="right"><a href="#contents">⬆️ Contents</a></p>

<a id="russian"></a>

# 🧊 image-keeper-dockerd

В compose-файле образ, собранный на этом хосте: `image: localhost/web:1.2`. Однажды образ пропадает: `docker image prune -a`, `docker system prune -a`, скрипт очистки, пересборка под тем же тегом. Следующий `docker compose up` пытается скачать `localhost/web` из реестра, не может, и сервис лежит.

image-keeper-dockerd хранит на диске копию каждого такого образа и загружает её обратно, когда образ пропал: в течение минуты, а по желанию ещё и прямо перед запуском compose-проекта. Реестр и сеть не нужны. Когда что-то не так, пишет в Telegram, метрики читает Prometheus.

Это версия [image-keeper](https://github.com/play4cake/image-keeper) для Docker Engine; image-keeper делает то же для Podman Quadlet.

<a id="ru-how"></a>
## ⚙️ Как работает

Небольшой сервис в контейнере сохраняет копии (Docker он читает через свой прокси), а скрипт на хосте загружает их обратно.

<p align="center"><img src="docs/how-it-works.png" alt="Как устроено: compose-файлы, контейнеры и KEEP_IMAGES называют образы, сервис сохраняет копии через свой прокси только для чтения, скрипт на хосте загружает пропавший образ обратно" width="100%"></p>

```
 /opt/**/compose.yaml   image: localhost/web:2.1      работающие и остановленные контейнеры   KEEP_IMAGES
              │ (только чтение)                               │                                │
              ▼                                               ▼                                ▼
 ┌──────────────────────────────┐  только GET ┌───────────────┐
 │ image-keeper-dockerd         │ ──────────▶ │ его прокси    │ ──▶ docker.sock
 │ раз в минуту: сохранить      │ (unix-сокет └───────────────┘
 │ изменившиеся копии           │  в томе)       без сети
 │                              │ ──▶ Telegram, /metrics
 └──────────────┬───────────────┘
                ▼
 /var/lib/image-keeper-dockerd/localhost_web_2.1.tar.zst + .name + .id
                ▲
                │ распаковать, проверить имя, docker load     (только если образа нет)
 image-keeper-dockerd ensure --all      таймер systemd: при загрузке и раз в минуту
 image-keeper-dockerd ensure --compose  ExecStartPre= юнита compose-проекта (по желанию)
```

- **Какие образы.** Сервис хранит образ, если имя подходит под `KEEP_REGEX` (по умолчанию `^localhost/`) и образ кому-то нужен: строка `image:` в compose-файле внутри `COMPOSE_ROOT` (по умолчанию `/opt`, до трёх уровней вложенности), контейнер (работающий или остановленный) или `KEEP_IMAGES`.
  - Раз в минуту сервис спрашивает у Docker список образов. Каждый нужный образ с новым ID сохраняется заново: `docker save` через API, `zstd`, затем атомарное переименование.
  - Копии образов, которые больше не нужны, удаляются. Если не найдено вообще ничего, ничего и не удаляется: скорее всего, папку прямо сейчас переписывают. Если compose-файл или папка не читаются, копии названных там образов остаются.
- **Прокси** работает вторым контейнером из того же образа.
  - Сети у него нет совсем: он слушает unix-сокет в томе, который подключён только к сервису.
  - Он пропускает пять запросов `GET`: список образов, список контейнеров (`containers/json?all=1`), `save` одного образа, `_ping` и `version`. Всё остальное получает 403 и до Docker не доходит: сервис не может ничего запустить, остановить, удалить или посмотреть подробно.
- **Скрипт на хосте** `image-keeper-dockerd ensure --all` запускается таймером systemd через 30 секунд после загрузки и дальше раз в минуту.
  - Если все образы на месте, он ничего не делает. Если какого-то нет, он распаковывает копию в папку, куда может зайти только root, проверяет, что в архиве ровно этот образ под этим именем, и делает `docker load`.
  - Сервис ему не нужен: скрипт работает, даже когда контейнеры лежат, и возвращает образ самого сервиса.
- **Перед запуском проекта** (по желанию): `ensure --compose /opt/myapp` загружает образы одного compose-проекта, для `ExecStartPre=` юнита, который делает `docker compose up`. Пример юнита лежит в `deploy/systemd/docker-compose@.service`.

<a id="ru-messages"></a>
## 🔔 Сообщения

Только когда что-то сломалось или починилось. Без настроек Telegram сервис пишет только в журнал.

| Сообщение | Откуда | Звук |
|---|---|---|
| ♻️ образа не было, загружен из копии | скрипт на хосте | 🔊 |
| ❌ образа нет, и копии нет (или она не загрузилась) | скрипт на хосте | 🔊 |
| ⚠️ не удалось сохранить копию | сервис | 🔊 |
| ⚠️ образ нужен, но его нет, и копии нет | сервис | 🔊 |
| ⚠️ мало места: новых копий нет, пока не освободится `MIN_FREE_MB` | сервис | 🔊 |
| ⚠️ Docker API не отвечает `API_ALERT_MINUTES` минут | сервис | 🔊 |
| ✅ та же проблема закончилась | оба | без звука |

Предупреждение приходит один раз и повторяется каждые `ALERT_REPEAT_HOURS` (24) часа, пока не исправлено. Если Telegram недоступен (например, при загрузке), сообщение ждёт на диске и уходит через минуту с пометкой ⏳.

<p align="center"><img src="docs/messages-ru.png" alt="Чат Telegram: образ загружен из копии, образа и копии нет (отправлено позже), мало места и тихое сообщение, что место снова есть" width="80%"><br><sub>Примеры сообщений (<code>UI_LANG=ru</code>): 🔊 со звуком, 🔕 без звука. Второе ждало сеть, поэтому в нём строка с ⏳.</sub></p>

<a id="ru-metrics"></a>
## 📈 Проверка и метрики

Сервис отвечает на порту `9890` своего контейнера. Порт не опубликован: хост может открыть его по адресу контейнера, а если раскомментировать `ports:` в `compose.yaml`, будет `127.0.0.1:9890`. Отдаёт счётчики и имена образов, без секретов.

- `/health`: `200`, пока Docker API отвечает и цикл жив, иначе `503`. Его использует healthcheck контейнера.
- `/metrics`: текстовый формат Prometheus.

| Метрика | Что значит |
|---|---|
| `image_keeper_up` | 1, если последний список образов пришёл из API |
| `image_keeper_images` | нужные образы (подходящие под `KEEP_REGEX`) |
| `image_keeper_image_protected{image}` | 1, если копия совпадает с образом сейчас или образа уже нет, а копия есть |
| `image_keeper_image_present{image}` | 1, если образ есть в Docker |
| `image_keeper_copy_bytes{image}`, `image_keeper_copy_timestamp_seconds{image}` | размер и время копии |
| `image_keeper_saves_total`, `image_keeper_save_errors_total` | сохранённые копии и сбои с запуска |
| `image_keeper_last_pass_timestamp_seconds`, `image_keeper_last_pass_duration_seconds` | последний проход |
| `image_keeper_disk_free_bytes` | свободное место под копии |
| `image_keeper_alerts_active`, `image_keeper_outbox_messages` | открытые предупреждения, ждущие сообщения |
| `image_keeper_telegram_sent_total`, `image_keeper_telegram_failed_total` | Telegram |

Посмотреть метрики изнутри контейнера:

```sh
docker exec image-keeper-dockerd wget -qO- 127.0.0.1:9890/metrics
```

<p align="center"><img src="docs/terminal-service.png" alt="Терминал: журнал сервиса с сохранёнными копиями, отчёт команды once и первые строки /metrics" width="90%"><br><sub>Сервис: журнал, <code>once</code> и начало <code>/metrics</code>. Данные вымышленные.</sub></p>

<a id="ru-need"></a>
## 📦 Что нужно

- Linux с systemd и Docker Engine с плагином compose (`docker compose`). Docker с root: скрипт на хосте делает `docker load` от root.
- bash 5, `zstd`, `curl`, `flock` (util-linux) на хосте, для скрипта. Чего нет, установщик доставит через `dnf` или `apt`.
- Сеть для первой сборки: образ собирается на хосте из `python:3.13-alpine`. Прокси работает из того же образа.
- Место под копии: примерно размер ваших локальных образов, сжатый.

Работают оба хранилища Docker: классическое и хранилище образов containerd (по умолчанию в Docker 29), где `docker save` пишет OCI layout.

<a id="ru-install"></a>
## 🚀 Установка

Если compose-файлы лежат в `/opt`:

```sh
git clone https://github.com/play4cake/image-keeper-dockerd.git
cd image-keeper-dockerd
sudo ./install.sh
```

Если они в другой папке, например в `/srv`, последняя команда такая:

```sh
sudo COMPOSE_ROOT=/srv ./install.sh
```

Установщик собирает образ (при сборке идут тесты), запускает два контейнера как compose-проект `image-keeper-dockerd` и ждёт, пока они станут healthy, ставит скрипт в `/usr/local/sbin/` и включает `image-keeper-dockerd-restore.timer`. Другие контейнеры не трогает. Первые копии появятся в течение минуты: `docker logs -f image-keeper-dockerd`.

Папку не удаляйте: compose-проект запущен из неё.

**Готовый образ.** Каждый релиз публикуется и в GitHub Container Registry: `ghcr.io/play4cake/image-keeper-dockerd:<версия>` (и `:latest`). Входить в реестр не нужно. Установщик по-прежнему собирает образ сам из исходников. Чтобы вместо этого запустить готовый образ с тем же `compose.yaml`:

```sh
export IK_IMAGE=ghcr.io/play4cake/image-keeper-dockerd IK_TAG=1.0.2
sudo -E HOSTNAME=$(uname -n) docker compose -p image-keeper-dockerd pull
sudo -E HOSTNAME=$(uname -n) docker compose -p image-keeper-dockerd up -d --no-build
```

Затем поставьте скрипт на хосте и таймер, как в разделе [Другие способы запуска](#ru-other).

**Подпись образа.** Начиная с 1.0.1 у каждого опубликованного образа есть подписанная аттестация происхождения сборки (SLSA): она подтверждает, что образ собран процессом релиза этого репозитория из коммита с тегом. Проверка через GitHub CLI:

```sh
gh attestation verify oci://ghcr.io/play4cake/image-keeper-dockerd:1.0.2 \
  --repo play4cake/image-keeper-dockerd
```

Дайджест образа сверяется с аттестацией.

**Telegram** не обязателен. Если у вас уже стоит [container-notify](https://github.com/play4cake/container-notify), image-keeper-dockerd возьмёт бота из `/etc/container-notify.env`. Иначе впишите `TG_BOT_TOKEN` и `TG_CHAT_ID` в файл настроек, ещё раз запустите установку из папки репозитория и отправьте тестовое сообщение:

```sh
sudo nano /etc/image-keeper-dockerd.env
sudo ./install.sh
sudo image-keeper-dockerd test
```

Все строки файла настроек с пояснениями есть в [`image-keeper-dockerd.env.example`](image-keeper-dockerd.env.example).

<a id="ru-other"></a>
## 🧩 Другие способы запуска

**Только контейнеры**, без установщика: копии сохраняются, но загружать их обратно некому, пока не поставите скрипт и таймер.

```sh
sudo HOSTNAME=$(uname -n) COMPOSE_ROOT=/opt docker compose up -d --build
sudo install -m 755 host/image-keeper-dockerd /usr/local/sbin/
sudo install -m 644 deploy/systemd/image-keeper-dockerd-restore.{service,timer} /etc/systemd/system/
sudo systemctl daemon-reload && sudo systemctl enable --now image-keeper-dockerd-restore.timer
```

**Compose-проект как юнит systemd**, образы загружаются прямо перед его запуском:

```sh
sudo install -m 644 deploy/systemd/docker-compose@.service /etc/systemd/system/
sudo systemctl daemon-reload && sudo systemctl enable --now docker-compose@myapp
```

Имя после `@` означает папку проекта: `docker-compose@myapp` запускает `/opt/myapp/compose.yaml`.

**В своём юните**: `ExecStartPre=-/usr/local/sbin/image-keeper-dockerd ensure localhost/web:2.1` (`-` значит, что сбой никогда не помешает запуску). Большой образ грузится долго: дайте юниту достаточный `TimeoutStartSec`.

<a id="ru-settings"></a>
## 🛠️ Настройки

`/etc/image-keeper-dockerd.env` (`600`, root), читается поверх `/etc/container-notify.env`, если тот есть. Контейнер и скрипт на хосте читают одни и те же файлы. Все настройки необязательны:

| Настройка | По умолчанию | Что значит |
|---|---|---|
| `TG_BOT_TOKEN`, `TG_CHAT_ID` | — | бот и чат Telegram; без них сообщений нет |
| `TG_THREAD_ID`, `TG_API_URL` | — | тема в группе; свой сервер Bot API |
| `HOST_LABEL` | имя хоста | подпись под каждым сообщением |
| `UI_LANG` | `en` | `en` или `ru` |
| `KEEP_REGEX` | `^localhost/` | какие образы хранить; простой ERE: его читают и скрипт (bash), и сервис (Python) |
| `KEEP_IMAGES` | — | образы, которые хранить, даже если их не называет ни compose-файл, ни контейнер; через запятую |
| `POLL_SECONDS` | `60` | как часто сервис смотрит список образов |
| `ZSTD_LEVEL` | `3` | 1 быстро и крупнее … 19 медленно и мельче |
| `MIN_FREE_MB` | `1024` | если места меньше, новых копий нет, одно предупреждение; `0` = не проверять |
| `ALERT_REPEAT_HOURS` | `24` | повтор неисправленного предупреждения; `0` = никогда |
| `API_ALERT_MINUTES` | `10` | предупредить, если Docker API молчит столько минут |
| `SAVE_TIMEOUT` | `1800` | секунд на одну копию |
| `LOCK_WAIT` | `80` | скрипт: сколько секунд ждать, пока другой запуск грузит тот же образ |
| `LOG_FILE_KB`, `LOG_FILES` | `1024`, `3` | файл журнала в `/var/lib/image-keeper-dockerd/logs`: размер и число старых; `0` = без файла |

`COMPOSE_ROOT` в этом файле не задаётся: это папка, которая монтируется в контейнер, её передают в `install.sh` или `docker compose`. Если у вас не `/opt`, указывайте её в каждой такой команде.

После изменения ещё раз запустите `sudo ./install.sh` из папки репозитория: он пересоздаст контейнеры с той же версией, часовым поясом и именем хоста. С готовым образом вместо этого повторите его команды из раздела [«Установка»](#ru-install). Скрипт на хосте читает файлы при каждом запуске.

Пишите простые строки `KEY=value`: без команд, без `$переменных` и без комментария после значения (Docker сочтёт его частью значения). Скрипт берёт только ключи из таблицы и никогда не выполняет файл.

Не поддерживаются: образы, закреплённые по digest (`name@sha256:…`, нет тега, под которым их вернуть), и `image:` с переменными (`${TAG}`): такие перечислите в `KEEP_IMAGES`.

<a id="ru-commands"></a>
## ⌨️ Команды

На хосте:

```sh
sudo image-keeper-dockerd status
sudo image-keeper-dockerd ensure --all
sudo image-keeper-dockerd ensure --compose /opt/web
sudo image-keeper-dockerd ensure localhost/web:2.1
sudo image-keeper-dockerd test
```

- `status`: все копии и их образы; код выхода 1, если какая-то копия старше своего образа.
- `ensure --all`: то, что запускает таймер.
- `ensure --compose /opt/web`: образы одного compose-проекта.
- `ensure localhost/web:2.1`: только названные образы.
- `test`: тестовое сообщение в Telegram с хоста.

В контейнере:

```sh
sudo docker exec image-keeper-dockerd python -m image_keeper once
sudo docker exec image-keeper-dockerd python -m image_keeper send-test
```

- `once`: один проход сейчас, с короткой сводкой.
- `send-test`: тестовое сообщение из контейнера.

Журналы:

```sh
docker logs image-keeper-dockerd
journalctl -t image-keeper-dockerd
```

- `docker logs`: что делал сервис.
- `journalctl -t`: что делал скрипт на хосте.

<p align="center"><img src="docs/terminal-restore.svg" alt="Анимированный терминал: docker image prune удаляет образ, status показывает, что его нет, ensure --all загружает его из копии, status снова в порядке" width="90%"><br><sub>Образ удалён и возвращён вручную; таймер сделает то же в течение минуты. Данные вымышленные. Статичный кадр: <a href="docs/terminal-restore.png">terminal-restore.png</a>.</sub></p>

<a id="ru-safety"></a>
## 🔒 Безопасность

- Сервис видит Docker только через свой прокси, и только пять запросов `GET`: список образов, список контейнеров, `save` одного образа, `_ping` и `version`. Ни `POST`, ни `DELETE`, ни inspect, ни exec, ни событий. У прокси нет сети; его сокет лежит в томе, который подключён только к сервису и только для чтения.
- Оба контейнера внутри от root, но без всех capabilities, с `no-new-privileges`, корневой системой только для чтения и лимитами памяти и процессов. Разделение SELinux выключено для обоих (`label=disable`): прокси нужен сокет Docker, а сервис читает папку compose без перемаркировки. Сервис пишет только в `/var/lib/image-keeper-dockerd`; папка compose подключена только для чтения.
- Сервис может прочитать все compose-файлы в `COMPOSE_ROOT` (и настройки, которые в них лежат), все образы и список контейнеров, и у него есть выход в интернет для Telegram. Если его захватят, утечь может именно это: обновляйте хост и образ.
- **Загрузку делает root на хосте, а не контейнер**: `docker load` может создать любой образ, поэтому контейнер такого права не получает.
- В папку копий сервис писать может, поэтому скрипт не доверяет копии как есть. Он распаковывает её в папку, куда может зайти только root, и загружает, только если там ровно ожидаемый образ (подходящий под `KEEP_REGEX`) ровно под этим именем: один `manifest.json`, один образ, без лишних тегов, ссылок и других файлов.
- Файлы настроек читаются как простые строки `KEY=value`, ничего из них не выполняется; файл, который принадлежит не root или доступен на запись другим, пропускается. Токен бота уходит в `curl` через stdin и никогда не попадает в журнал. Имена в сообщениях экранируются для HTML.
- Копия содержит весь образ целиком. Не кладите `/var/lib/image-keeper-dockerd` (`700`, root) в бэкапы, которые читают другие люди.

Подробнее в [SECURITY.md](SECURITY.md).

<a id="ru-tests"></a>
## 🧪 Тесты

Сервис против поддельного Docker API и поддельного Bot API:

```sh
python3 -m unittest discover -s tests -v
```

Скрипт на хосте против поддельного `docker`, root не нужен:

```sh
bash tests/hook.sh
```

Всё целиком с настоящим Docker, только на одноразовой ВМ:

```sh
sudo bash tests/real-docker.sh
```

Те же юнит-тесты идут при сборке образа: если они не прошли, образа не будет. В CI ещё ShellCheck, проверка на секреты (`tools/audit.sh`), `systemd-analyze verify`, `docker compose config` и вся цепочка на настоящем Docker: `install.sh`, копия через прокси, образ удаляется и возвращается таймером и через `ensure --compose`.

<a id="ru-remove"></a>
## 🧹 Обновить и удалить

Обновить: собирается новый образ, контейнеры пересоздаются, только если что-то изменилось.

```sh
git pull && sudo ./install.sh
```

Удалить контейнеры, таймер и скрипт на хосте:

```sh
sudo ./install.sh --uninstall
```

`--uninstall` оставляет копии (`/var/lib/image-keeper-dockerd`), настройки и образ. Если не нужны, удалите руками.

<a id="ru-problems"></a>
## ❓ Если что-то не так

- **Контейнер unhealthy**: `docker logs image-keeper-dockerd-proxy`. Чаще всего прокси не может прочитать `/var/run/docker.sock`.
- **Образ не хранится**: подходит ли имя под `KEEP_REGEX`? Назван ли он в compose-файле внутри `COMPOSE_ROOT` (не глубже трёх уровней, не в скрытой папке), в контейнере или в `KEEP_IMAGES`? `docker exec image-keeper-dockerd python -m image_keeper once` покажет, что найдено.
- **Нет копии большого образа**: ищите `could not save` в журнале; увеличьте `SAVE_TIMEOUT` или освободите место.
- **Нет сообщений**: `sudo image-keeper-dockerd test`. Если с хоста работает, а из контейнера нет, у контейнера нет выхода в интернет.

<a id="ru-license"></a>
## 📄 Лицензия

[MIT](LICENSE).

<p align="right"><a href="#contents">⬆️ Содержание</a></p>
