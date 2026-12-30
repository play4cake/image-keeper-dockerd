#!/usr/bin/env bash
# EN: Installs or updates image-keeper-dockerd on this host (root, Docker Engine with the compose plugin):
#     the image image-keeper-dockerd:<version>     built here (the tests run during the build)
#     compose.yaml                                 started as the project "image-keeper-dockerd" (the service + its proxy)
#     host/image-keeper-dockerd                    -> /usr/local/sbin/ (loads lost images back)
#     deploy/systemd/image-keeper-dockerd-restore.{service,timer} -> /etc/systemd/system/ (at boot and every minute)
#     settings: /etc/image-keeper-dockerd.env (created if missing), on top of /etc/container-notify.env if that exists
#
#     sudo ./install.sh                          install or update
#     sudo COMPOSE_ROOT=/srv ./install.sh        your compose files are under /srv, not /opt
#     sudo ./install.sh --uninstall              remove the containers, the timer and the script; copies, settings and image stay
#   Keep this folder: the compose project is started from it, and an update is "git pull && sudo ./install.sh".
# RU: Ставит или обновляет image-keeper-dockerd на этом хосте (root, Docker Engine с плагином compose):
#     образ image-keeper-dockerd:<версия>          собирается здесь (тесты идут во время сборки)
#     compose.yaml                                 запускается как проект "image-keeper-dockerd" (сервис + его прокси)
#     host/image-keeper-dockerd                    -> /usr/local/sbin/ (загружает пропавшие образы обратно)
#     deploy/systemd/image-keeper-dockerd-restore.{service,timer} -> /etc/systemd/system/ (при загрузке и каждую минуту)
#     настройки: /etc/image-keeper-dockerd.env (создаётся, если нет), поверх /etc/container-notify.env, если он есть
#
#     sudo ./install.sh                          установить или обновить
#     sudo COMPOSE_ROOT=/srv ./install.sh        ваши compose-файлы лежат в /srv, а не в /opt
#     sudo ./install.sh --uninstall              удалить контейнеры, таймер и скрипт; копии, настройки и образ остаются
#   Не удаляйте эту папку: из неё запускается compose-проект, а обновление - это "git pull && sudo ./install.sh".
set -Eeuo pipefail

BIN="/usr/local/sbin/image-keeper-dockerd"
# EN: sudo on RHEL-like systems does not look into /usr/local/sbin
# RU: sudo в системах вроде RHEL не ищет в /usr/local/sbin
LINK="/usr/sbin/image-keeper-dockerd"
KEEP_DIR="/var/lib/image-keeper-dockerd"
OWN_ENV="/etc/image-keeper-dockerd.env"
SHARED_ENV="/etc/container-notify.env"
UNIT_DIR="/etc/systemd/system"
UNITS=(image-keeper-dockerd-restore.service image-keeper-dockerd-restore.timer)
PROJECT="image-keeper-dockerd"

UNINSTALL=0
for arg in "$@"; do
  case "$arg" in
    --uninstall) UNINSTALL=1 ;;
    -h|--help)
      case ${LC_ALL:-${LC_MESSAGES:-${LANG:-}}} in ru*) l=RU ;; *) l=EN ;; esac
      awk -v l="$l:" 'NR > 1 && !/^#/ {exit} /^# (EN|RU): / {on = $2 == l; sub(/(EN|RU): /, "")} on {sub(/^# ?/, ""); print}' "$0"
      exit 0 ;;
    *)           echo "unknown option: $arg (see --help)" >&2; exit 2 ;;
  esac
done
[[ $EUID -eq 0 ]] || { echo "run it as root: sudo ./install.sh" >&2; exit 1; }
command -v systemctl >/dev/null || { echo "systemd is needed" >&2; exit 1; }
command -v docker >/dev/null || { echo "docker is not installed" >&2; exit 1; }
docker compose version >/dev/null 2>&1 || { echo "the docker compose plugin is not installed" >&2; exit 1; }
cd "$(dirname "$0")"

if (( UNINSTALL )); then
  systemctl disable --now image-keeper-dockerd-restore.timer 2>/dev/null || true
  for u in "${UNITS[@]}"; do rm -f "${UNIT_DIR:?}/$u"; done
  systemctl daemon-reload
  # EN: the volume held only the proxy socket
  # RU: в томе был только сокет прокси
  docker compose -p "$PROJECT" down -v 2>/dev/null || true
  [[ -L "$LINK" ]] && rm -f "$LINK"
  rm -f "$BIN"
  echo "Removed. The copies are still in $KEEP_DIR, the settings in $OWN_ENV (if any),"
  echo "the image in docker: delete them if you don't need them."
  exit 0
fi

(( BASH_VERSINFO[0] >= 5 )) || { echo "bash 5 is needed" >&2; exit 1; }
need=()
command -v zstd  >/dev/null || need+=(zstd)
command -v curl  >/dev/null || need+=(curl)
command -v flock >/dev/null || need+=(util-linux)
if (( ${#need[@]} )); then
  echo "==> installing: ${need[*]}"
  if   command -v dnf     >/dev/null; then dnf install -y "${need[@]}"
  elif command -v apt-get >/dev/null; then apt-get update -qq || true; apt-get install -y "${need[@]}"
  fi
  for tool in zstd curl flock; do command -v "$tool" >/dev/null || { echo "please install: $tool" >&2; exit 1; }; done
fi

VERSION=$(sed -n 's/^__version__ = "\(.*\)"/\1/p' image_keeper/__init__.py)
[[ -n "$VERSION" ]] || { echo "can't read the version from image_keeper/__init__.py" >&2; exit 1; }

echo "==> the host script $BIN"
install -m 755 host/image-keeper-dockerd "$BIN"
[[ -e "$LINK" ]] || ln -s "$BIN" "$LINK"
install -d -m 700 "$KEEP_DIR"

if [[ ! -f "$OWN_ENV" ]]; then
  {
    echo "# image-keeper-dockerd settings, see image-keeper-dockerd.env.example."
    if [[ -f "$SHARED_ENV" ]]; then echo "# Telegram: the bot of $SHARED_ENV; anything set here wins."
    else echo "# Without TG_BOT_TOKEN and TG_CHAT_ID nothing is sent."; fi
    echo "UI_LANG=en"
  } > "$OWN_ENV"
fi
chmod 600 "$OWN_ENV"
if [[ -f "$SHARED_ENV" ]]; then echo "==> settings: $SHARED_ENV + $OWN_ENV"; else echo "==> settings: $OWN_ENV"; fi

echo "==> image-keeper-dockerd:$VERSION and its proxy (the tests run inside the build)"
HOST_TZ=$(timedatectl show -p Timezone --value 2>/dev/null || true)
[[ "$HOST_TZ" =~ ^[A-Za-z0-9_+/-]+$ ]] || HOST_TZ=UTC
COMPOSE_ROOT="${COMPOSE_ROOT:-/opt}"
[[ -d "$COMPOSE_ROOT" ]] || { echo "no folder $COMPOSE_ROOT (COMPOSE_ROOT)" >&2; exit 1; }
IK_TAG="$VERSION" HOSTNAME="$(uname -n)" TZ="$HOST_TZ" COMPOSE_ROOT="$COMPOSE_ROOT" \
  docker compose -p "$PROJECT" up -d --build --wait --quiet-pull

echo "==> the restore timer"
for u in "${UNITS[@]}"; do install -m 644 "deploy/systemd/$u" "$UNIT_DIR/$u"; done
if command -v restorecon >/dev/null; then            # only what this script wrote · только то, что записал этот скрипт
  restorecon -F "$BIN" "${UNITS[@]/#/$UNIT_DIR/}" 2>/dev/null || true
  restorecon -RF "$KEEP_DIR" 2>/dev/null || true
fi
systemctl daemon-reload
systemctl enable --now image-keeper-dockerd-restore.timer

echo "Done. The first copies are being saved now:"
echo "  docker logs -f image-keeper-dockerd      image-keeper-dockerd status"
echo "  docker exec image-keeper-dockerd python -m image_keeper send-test"
