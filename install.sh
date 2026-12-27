#!/usr/bin/env bash
# Installs or updates image-keeper-dockerd on this host (root, Docker Engine with the compose plugin):
#   the image image-keeper-dockerd:<version>     built here (the tests run during the build)
#   compose.yaml                                 started as the project "image-keeper-dockerd" (the service + its proxy)
#   host/image-keeper-dockerd                    -> /usr/local/sbin/ (loads lost images back)
#   deploy/systemd/image-keeper-dockerd-restore.{service,timer} -> /etc/systemd/system/ (at boot and every minute)
#   settings: /etc/image-keeper-dockerd.env (created if missing), on top of /etc/container-notify.env if that exists
#
#   sudo ./install.sh                          install or update
#   sudo COMPOSE_ROOT=/srv ./install.sh        your compose files are under /srv, not /opt
#   sudo ./install.sh --uninstall              remove the containers, the timer and the script; copies, settings and image stay
# Keep this folder: the compose project is started from it, and an update is "git pull && sudo ./install.sh".
set -Eeuo pipefail

BIN="/usr/local/sbin/image-keeper-dockerd"
LINK="/usr/sbin/image-keeper-dockerd"       # sudo on RHEL-like systems does not look into /usr/local/sbin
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
    -h|--help)   sed -n '2,13p' "$0" | sed 's/^# \{0,1\}//'; exit 0 ;;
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
  docker compose -p "$PROJECT" down -v 2>/dev/null || true          # the volume held only the proxy socket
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
if command -v restorecon >/dev/null; then            # only what this script wrote
  restorecon -F "$BIN" "${UNITS[@]/#/$UNIT_DIR/}" 2>/dev/null || true
  restorecon -RF "$KEEP_DIR" 2>/dev/null || true
fi
systemctl daemon-reload
systemctl enable --now image-keeper-dockerd-restore.timer

echo "Done. The first copies are being saved now:"
echo "  docker logs -f image-keeper-dockerd      image-keeper-dockerd status"
echo "  docker exec image-keeper-dockerd python -m image_keeper send-test"
