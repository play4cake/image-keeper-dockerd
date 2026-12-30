#!/usr/bin/env bash
# EN: End-to-end test on a real host: root, Docker Engine with the compose plugin, systemd, network for two
#   small base images. Use a disposable VM (the GitHub runner is one): it installs image-keeper-dockerd,
#   builds a local image, names it in a compose file, waits for the copy, deletes the image and checks
#   that the restore timer brings it back. Then it removes everything it made.
#     sudo bash tests/real-docker.sh
# RU: Сквозной тест на настоящем хосте: root, Docker Engine с плагином compose, systemd, сеть для двух
#   маленьких базовых образов. Берите одноразовую ВМ (runner GitHub как раз такая): он ставит image-keeper-dockerd,
#   собирает локальный образ, называет его в compose-файле, ждёт копию, удаляет образ и проверяет,
#   что таймер восстановления его вернул. Затем удаляет всё, что создал.
#     sudo bash tests/real-docker.sh
set -Eeuo pipefail
cd "$(dirname "$0")/.."
[[ $EUID -eq 0 ]] || { echo "run it as root on a disposable host" >&2; exit 1; }
for f in /usr/local/sbin/image-keeper-dockerd /var/lib/image-keeper-dockerd /etc/image-keeper-dockerd.env \
         /etc/systemd/system/image-keeper-dockerd-restore.timer; do
  [[ ! -e "$f" ]] || { echo "$f exists: this host is in use, the test stops here" >&2; exit 1; }
done

IMG=localhost/image-keeper-test:1
ROOT=$(mktemp -d)
COPY=/var/lib/image-keeper-dockerd/localhost_image-keeper-test_1.tar.zst
ctx=$(mktemp -d)

fail() {
  echo "FAIL: $*" >&2
  docker logs --tail 20 image-keeper-dockerd >&2 || true
  journalctl -t image-keeper-dockerd --since "-10min" --no-pager | tail -n 10 >&2 || true
  exit 1
}
cleanup() {
  COMPOSE_ROOT="$ROOT" ./install.sh --uninstall >/dev/null 2>&1 || true
  docker rmi -f "$IMG" >/dev/null 2>&1 || true
  rm -rf /var/lib/image-keeper-dockerd /etc/image-keeper-dockerd.env "$ctx" "$ROOT"
}
trap cleanup EXIT

printf 'FROM docker.io/library/busybox:1.37\nCMD ["sleep", "3600"]\n' > "$ctx/Dockerfile"
docker build -q -t "$IMG" "$ctx" >/dev/null
mkdir -p "$ROOT/app"
printf 'services:\n  app:\n    image: %s\n' "$IMG" > "$ROOT/app/compose.yaml"

COMPOSE_ROOT="$ROOT" ./install.sh
systemctl is-active -q image-keeper-dockerd-restore.timer || fail "the restore timer is not active"
docker exec image-keeper-dockerd python -m image_keeper healthcheck || fail "image-keeper-dockerd is not healthy"
for _ in $(seq 120); do [[ -f "$COPY" ]] && break; sleep 1; done
[[ -f "$COPY" ]] || fail "no copy 2 minutes after the install"
[[ "$(cat /var/lib/image-keeper-dockerd/localhost_image-keeper-test_1.name)" == "$IMG" ]] || fail "no .name file"
echo "ok: the container saved the copy"

# EN: ask_proxy <request line>: the status code the proxy answers image-keeper with
# RU: ask_proxy <строка запроса>: код ответа, который прокси даёт image-keeper
ask_proxy() {
  docker exec image-keeper-dockerd python -c 'import socket, sys
s = socket.socket(socket.AF_UNIX); s.settimeout(10); s.connect("/proxy/docker.sock")
s.sendall(sys.argv[1].encode() + b"\r\nHost: x\r\n\r\n"); print(s.recv(64).split()[1].decode())' "$1"
}
for r in "GET /containers/json HTTP/1.1" "GET /events HTTP/1.1" "POST /images/json HTTP/1.1" "GET /info HTTP/1.1" \
         "POST /images/load HTTP/1.1" "GET /containers/image-keeper-dockerd/json HTTP/1.1"; do
  [[ "$(ask_proxy "$r")" == 403 ]] || fail "the proxy let through: $r"
done
[[ "$(ask_proxy "GET /images/json HTTP/1.1")" == 200 ]] || fail "the proxy does not give the list of images"
[[ "$(ask_proxy "GET /containers/json?all=1 HTTP/1.1")" == 200 ]] || fail "the proxy does not give the containers"
[[ "$(docker inspect image-keeper-dockerd-proxy --format '{{.HostConfig.NetworkMode}}')" == none ]] || fail "the proxy has a network"
echo "ok: the proxy gives read-only image requests only and has no network"

docker rmi -f "$IMG" >/dev/null
for _ in $(seq 120); do docker image inspect "$IMG" >/dev/null 2>&1 && break; sleep 1; done
docker image inspect "$IMG" >/dev/null 2>&1 || fail "the timer did not load the image back"
log_text=$(journalctl -t image-keeper-dockerd --since "-5min" --no-pager 2>/dev/null || true)
grep -q 'was missing, loaded from the copy' <<<"$log_text" || fail "no log line about the load"
echo "ok: the restore timer loaded the image back"

docker rmi -f "$IMG" >/dev/null
image-keeper-dockerd ensure --compose "$ROOT/app" || fail "ensure --compose"
docker image inspect "$IMG" >/dev/null 2>&1 || fail "ensure --compose did not load the image"
image-keeper-dockerd status || fail "status"
echo "real docker: all tests passed"
