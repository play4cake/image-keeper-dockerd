#!/usr/bin/env bash
# EN: The host script (host/image-keeper-dockerd) against a fake docker and a fake Bot API: no root, no
#   real images, nothing is sent to the real Telegram. Needs bash 5, python3, curl, zstd, flock, tar.
# RU: Скрипт на хосте (host/image-keeper-dockerd) с поддельным docker и поддельным Bot API: без root, без
#   настоящих образов, в настоящий Telegram ничего не уходит. Нужны bash 5, python3, curl, zstd, flock, tar.
set -euo pipefail
cd "$(dirname "$0")/.."
tmp=$(mktemp -d); port="${TEST_PORT:-8099}"
python3 tests/mock_bot_api.py "$port" "$tmp/tg.log" & mock=$!
trap 'kill "$mock" 2>/dev/null || true; rm -rf "$tmp"' EXIT
mkdir -p "$tmp/bin" "$tmp/store" "$tmp/stacks" "$tmp/keep"
cp tests/fake-docker.sh "$tmp/bin/docker"
# EN: keep the test runs out of the system log
# RU: чтобы тесты не попадали в системный журнал
printf '#!/bin/sh\nexit 0\n' > "$tmp/bin/logger"
chmod +x "$tmp"/bin/*
export PATH="$tmp/bin:$PATH" FAKE_STORE="$tmp/store" IMAGE_KEEPER_ENV="$tmp/settings" TMPDIR="$tmp"
unset JOURNAL_STREAM
IK=host/image-keeper-dockerd
for _ in $(seq 50); do curl -s -o /dev/null "http://127.0.0.1:$port/" -X POST -d text= && break; sleep 0.1; done

paths() { printf 'KEEP_DIR=%q\nLOCK_FILE=%q\nSTATE_DIR=%q\n' "$tmp/keep" "$tmp/lock" "$tmp/state"; }
# EN: settings [extra lines]: Telegram on, everything inside $tmp
# RU: settings [ещё строки]: Telegram включён, всё внутри $tmp
settings() {
  { paths
    printf 'TG_BOT_TOKEN=1:test\nTG_CHAT_ID=1\nTG_API_URL=http://127.0.0.1:%s\nHOST_LABEL=test-host\n' "$port"
    (( $# )) && printf '%s\n' "$@"; } > "$tmp/settings"
  chmod 600 "$tmp/settings"
}
fail()  { echo "FAIL: $*"; echo "--- telegram:"; cat "$tmp/tg.log"; exit 1; }
has()   { grep -qF -- "$1" "$tmp/tg.log" || fail "no message with \"$1\""; }
hasnt() { ! grep -qF -- "$1" "$tmp/tg.log" || fail "unexpected \"$1\""; }
count() { [[ "$(grep -cF -- "$1" "$tmp/tg.log")" == "$2" ]] || fail "expected $2 x \"$1\""; }
quiet() { : > "$tmp/tg.log"; }
full()  { if [[ "${1##*/}" == *:* ]]; then printf '%s' "$1"; else printf '%s:latest' "$1"; fi; }
enc()   { local s; s=$(full "$1"); s="${s//\//%}"; printf '%s' "${s//:/^}"; }
hex()   { printf '%064x' "$1"; }
image() { hex "$2" > "$tmp/store/$(enc "$1")"; }                  # image <name> <id number> · image <имя> <номер id>
rmi()   { rm -f "$tmp/store/$(enc "$1")"; }
there() { [[ -f "$tmp/store/$(enc "$1")" ]]; }
idof()  { cat "$tmp/store/$(enc "$1")"; }
ref()   { local n; n=$(full "$1"); if [[ "$n" != */* ]]; then printf 'docker.io/library/%s' "$n"; else printf '%s' "$n"; fi; }
# EN: manifest <id number> <name>...: manifest.json as docker save (25+) writes it
# RU: manifest <номер id> <имя>...: manifest.json, как его пишет docker save (25+)
manifest() {
  local tags="" n id="$1"; shift
  for n in "$@"; do tags+="${tags:+,}\"$n\""; done
  printf '[{"Config":"blobs/sha256/%s","RepoTags":[%s],"Layers":["blobs/sha256/%s"]}]' "$(hex "$id")" "$tags" "$(hex 99)"
}
# EN: index <name>: index.json as docker save (25+) writes it
# RU: index <имя>: index.json, как его пишет docker save (25+)
index() {
  printf '{"schemaVersion":2,"mediaType":"application/vnd.oci.image.index.v1+json","manifests":[{"mediaType":"application/vnd.oci.image.index.v1+json","digest":"sha256:%s","size":855,"annotations":{"io.containerd.image.name":"%s","org.opencontainers.image.ref.name":"%s"}}]}' \
    "$(hex 98)" "$(ref "$1")" "$(full "$1" | sed 's/.*://')"
}
# EN: mkarchive <file.tar.zst> <manifest> [index.json] [repositories]
# RU: mkarchive <файл.tar.zst> <манифест> [index.json] [repositories]
mkarchive() {
  local d; d=$(mktemp -d)
  mkdir -p "$d/blobs/sha256"; : > "$d/blobs/sha256/$(hex 99)"
  printf '%s' "$2" > "$d/manifest.json"; printf '{"imageLayoutVersion":"1.0.0"}' > "$d/oci-layout"
  local files=(blobs manifest.json oci-layout)
  if [[ -n "${3:-}" ]]; then printf '%s' "$3" > "$d/index.json"; files+=(index.json); fi
  if [[ -n "${4:-}" ]]; then printf '%s' "$4" > "$d/repositories"; files+=(repositories); fi
  tar -cf - -C "$d" "${files[@]}" | zstd -q -f -o "$1"
  rm -rf "$d"
}
# EN: mkcopy <image> <id number> [manifest] [index] [repositories]: a copy as the container writes it
# RU: mkcopy <образ> <номер id> [манифест] [index] [repositories]: копия, как её пишет контейнер
mkcopy() {
  local n b; n=$(full "$1"); b="${n//\//_}"; b="$tmp/keep/${b//:/_}"
  mkarchive "$b.tar.zst" "${3:-$(manifest "$2" "$n")}" "${4-$(index "$n")}" "${5:-}"
  printf '%s\n' "$n" > "$b.name"; hex "$2" > "$b.id"
}
stack() { mkdir -p "$tmp/stacks/$1"; printf 'services:\n  app:\n    image: %s\n' "$2" > "$tmp/stacks/$1/compose.yaml"; }

settings

# EN: --- ensure --all: a missing image comes back from its copy, with a message; the next run is silent
# RU: --- ensure --all: пропавший образ возвращается из копии, с сообщением; следующий запуск молчит
image localhost/web:1 1; mkcopy localhost/web:1 1
rmi localhost/web:1; quiet
$IK ensure --all || fail "ensure --all failed"
there localhost/web:1 || fail "the image was not loaded"
[[ "$(idof localhost/web:1)" == "$(hex 1)" ]] || fail "a wrong image was loaded"
has "♻️ Image localhost/web:1 was missing"; has "test-host · image-keeper-dockerd"
quiet; $IK ensure --all; hasnt "♻️"
[[ -z "$(find "$tmp" -maxdepth 1 -name 'image-keeper-dockerd.*')" ]] || fail "the unpacked archive was left behind"
echo "ok: ensure --all loads a missing image"

# EN: --- the older archive form (no index.json, with repositories) and no tag = :latest
# RU: --- старый вид архива (без index.json, с repositories) и без тега = :latest
mkcopy localhost/plain 2 "$(manifest 2 localhost/plain:latest)" "" '{"localhost/plain":{"latest":"'"$(hex 2)"'"}}'
quiet; $IK ensure localhost/plain; there localhost/plain:latest || fail "the older archive form"; has "♻️ Image localhost/plain:latest"
echo "ok: older archive form"

# EN: --- ensure --compose: the images named in the compose files of a folder
# RU: --- ensure --compose: образы, названные в compose-файлах папки
stack app localhost/app:3; mkcopy localhost/app:3 3; quiet
$IK ensure --compose "$tmp/stacks/app"; there localhost/app:3 || fail "ensure --compose"
echo "ok: ensure --compose"

# EN: --- registry images, digests and strange names are left alone
# RU: --- образы из реестра, digest и странные имена не трогаются
image nginx:1 4; rmi nginx:1; quiet
# shellcheck disable=SC2016  # '$(touch x)' must stay literal: the script must not run it · '$(touch x)' остаётся текстом: скрипт не должен это выполнить
for i in nginx:1 "localhost/web@sha256:$(hex 5)" 'localhost/bad;name:1' '$(touch x)'; do
  $IK ensure "$i" || fail "ensure must not fail for $i"
done
! there nginx:1 || fail "ensure touched a registry image"
[[ ! -s "$tmp/tg.log" ]] || fail "messages about images that are not ours"
echo "ok: other images are left alone"

# EN: --- no image and no copy: ensure <image> fails, one loud message, a quiet one when it is back;
#   --all only looks at images that have a copy; the alert state is kept in STATE_DIR
# RU: --- нет ни образа, ни копии: ensure <образ> завершается ошибкой, одно громкое сообщение и тихое, когда он вернулся;
#   --all смотрит только образы, у которых есть копия; состояние алерта хранится в STATE_DIR
quiet
if $IK ensure localhost/ghost:1; then fail "ensure must fail without image and copy"; fi
if $IK ensure localhost/ghost:1; then fail "ensure must fail without image and copy"; fi
count "❌ localhost/ghost:1" 1; has "there is no copy"
[[ -f "$tmp/state/load-localhost_ghost_1" && ! -e "$tmp/keep/.alerts" ]] || fail "the alert state is not in STATE_DIR"
image localhost/ghost:1 6; $IK ensure localhost/ghost:1; has "✅ localhost/ghost:1 is there again"
echo "ok: an image that can't be helped"

# --- a broken copy: ensure fails with its own message · битая копия: ensure завершается ошибкой со своим сообщением ---
echo junk > "$tmp/keep/localhost_broken_1.tar.zst"; echo localhost/broken:1 > "$tmp/keep/localhost_broken_1.name"; quiet
if $IK ensure --all; then fail "ensure must fail with a broken copy"; fi
has "❌ localhost/broken:1"; has "its copy did not load"
rm -f "$tmp/keep/localhost_broken_1."*
echo "ok: a broken copy"

# EN: --- the copies folder can be written by the container: a copy with another name in it, more than
#   one name, another image, another spelling of a key, extra files or a link is never loaded
# RU: --- в папку копий может писать контейнер: копия с другим именем внутри, с несколькими
#   именами, с другим образом, с другой записью ключа, с лишними файлами или ссылка никогда не загружается
image localhost/victim:1 7; image app:1 8
c="\"Config\":\"blobs/sha256/$(hex 9)\""
l="\"Layers\":[\"blobs/sha256/$(hex 99)\"]"
cases=(
  "$(manifest 9 localhost/victim:1)|$(index localhost/evil:1)|"
  "$(manifest 9 localhost/evil:1 localhost/victim:1)|$(index localhost/evil:1)|"
  "[{$c,\"RepoTags\":[\"localhost/evil:1\"],$l,\"repotags\":[\"localhost/victim:1\"]}]|$(index localhost/evil:1)|"
  "[{$c,\"RepoTags\":[\"localhost/evil:1\"],$l},{$c,\"RepoTags\":[\"localhost/victim:1\"],$l}]|$(index localhost/evil:1)|"
  "[{$c,\"RepoTags\":[\"localhost/evil:1\"],$l,\"Repo\\u0054ags\":[\"localhost/victim:1\"]}]|$(index localhost/evil:1)|"
  "$(manifest 9 localhost/evil:1)|$(index localhost/victim:1)|"
  "$(manifest 9 localhost/evil:1)|$(index localhost/evil:1 | sed 's#"annotations":{#"annotations":{"io.containerd.image.NAME":"docker.io/library/app:1",#')|"
  "$(manifest 9 localhost/evil:1)|$(index localhost/evil:1 | sed 's#"io.containerd.image.name"#"io.containerd.image.n\\u0061me"#')|"
  "$(manifest 9 localhost/evil:1)|$(index localhost/evil:1 | sed 's#"manifests":\[{\(.*\)}\]#"manifests":[{\1},{\1}]#')|"
  "$(manifest 9 localhost/evil:1)|$(index localhost/evil:1)|{\"localhost/victim\":{\"1\":\"$(hex 9)\"}}"
)
for case in "${cases[@]}"; do
  IFS='|' read -r m i r <<<"$case"
  mkcopy localhost/evil:1 9 "$m" "$i" "$r"; quiet
  if $IK ensure localhost/evil:1; then fail "a strange copy was loaded: $case"; fi
  [[ "$(idof localhost/victim:1)" == "$(hex 7)" && "$(idof app:1)" == "$(hex 8)" ]] || fail "another image was replaced: $case"
  ! there localhost/evil:1 || fail "a strange copy was loaded: $case"
done
# EN: an extra file in the archive
# RU: лишний файл в архиве
d=$(mktemp -d); mkdir -p "$d/blobs/sha256"; manifest 9 localhost/evil:1 > "$d/manifest.json"; echo x > "$d/extra"
tar -cf - -C "$d" blobs manifest.json extra | zstd -q -f -o "$tmp/keep/localhost_evil_1.tar.zst"; rm -rf "$d"
if $IK ensure localhost/evil:1; then fail "an archive with an extra file was loaded"; fi
rm -f "$tmp/keep/localhost_evil_1.tar.zst"
mkarchive "$tmp/elsewhere.tar.zst" "$(manifest 9 localhost/evil:1)" "$(index localhost/evil:1)"
ln -s "$tmp/elsewhere.tar.zst" "$tmp/keep/localhost_evil_1.tar.zst"
if $IK ensure localhost/evil:1; then fail "a link was followed to a copy"; fi
rm -f "$tmp/keep/localhost_evil_1."* "$tmp/elsewhere.tar.zst"
echo "ok: only an archive of exactly the asked image is loaded"

# EN: --- a plain name without a domain: index.json says docker.io/library/<name>
# RU: --- простое имя без домена: в index.json записано docker.io/library/<имя>
settings 'KEEP_REGEX=^(localhost/|tool:)'
mkcopy tool:5 11; quiet; $IK ensure tool:5; there tool:5 || fail "a plain name was not loaded"
settings
echo "ok: plain names"

# --- the repeat of a message that is still true · повтор сообщения, которое ещё актуально ---
settings ALERT_REPEAT_HOURS=1; quiet
echo $(( $(date +%s) - 7200 )) > "$tmp/state/load-localhost_ghost_1"; rmi localhost/ghost:1
if $IK ensure localhost/ghost:1; then fail "ensure must fail"; fi
count "❌ localhost/ghost:1" 1
image localhost/ghost:1 6; $IK ensure localhost/ghost:1; settings
echo "ok: a message is repeated"

# EN: --- Telegram can't be reached: the message waits in the outbox for the container
# RU: --- Telegram недоступен: сообщение ждёт контейнер в папке outbox
settings "TG_API_URL=http://127.0.0.1:9"
rmi localhost/web:1; quiet; $IK ensure --all
compgen -G "$tmp/keep/.outbox/*.msg" >/dev/null || fail "the message was not kept"
f=$(compgen -G "$tmp/keep/.outbox/*.msg" | head -n1)
[[ "$(head -n1 "$f")" == 1 ]] || fail "the outbox file must start with the loud flag"
if ! grep -qF "♻️ Image localhost/web:1" "$f" || ! grep -qF "⏳" "$f"; then fail "the outbox file has no text"; fi
# EN: ... but never through a link that the container could put in place of the outbox folder
# RU: ... но никогда не через ссылку, которую контейнер мог бы подложить вместо папки outbox
rm -rf "$tmp/keep/.outbox"; mkdir "$tmp/other"; ln -s "$tmp/other" "$tmp/keep/.outbox"
rmi localhost/web:1; $IK ensure --all; there localhost/web:1 || fail "no restore with a strange outbox"
[[ -z "$(ls -A "$tmp/other")" ]] || fail "the message was written where the link points"
rm -f "$tmp/keep/.outbox"; settings
echo "ok: messages wait for the network"

# --- no Telegram settings: the same work, no messages · нет настроек Telegram: та же работа, без сообщений ---
paths > "$tmp/settings"
rmi localhost/web:1; quiet; $IK ensure --all
there localhost/web:1 || fail "no restore without Telegram"
[[ ! -s "$tmp/tg.log" ]] || fail "a message without Telegram settings"
echo "ok: without Telegram"

# --- Russian · русский ---
settings UI_LANG=ru; rmi localhost/web:1; quiet; $IK ensure --all
has "♻️ Образ localhost/web:1 пропал"
echo "ok: ru"

# EN: --- settings are plain lines: nothing in them is run, and the environment does not count
# RU: --- настройки - простые строки: ничего из них не выполняется, а окружение не учитывается
settings "HOST_LABEL=my host \$(touch $tmp/ran) \`touch $tmp/ran2\`" 'KEEP_REGEX="^localhost/"'
rmi localhost/web:1; quiet; $IK ensure --all
[[ ! -e "$tmp/ran" && ! -e "$tmp/ran2" ]] || fail "a command in the settings was run"
# shellcheck disable=SC2016  # the text itself, not run: that is what is checked · сам текст, не запускается: это и проверяется
has 'my host $(touch'
# EN: --- HTML in the texts is escaped (bash 5.2+ would turn "<" into "<lt;" without shopt -u patsub_replacement)
# RU: --- HTML в текстах экранируется (bash 5.2+ превратил бы "<" в "<lt;" без shopt -u patsub_replacement)
settings "HOST_LABEL=a<b>&c"; rmi localhost/web:1; quiet; $IK ensure --all
has 'a&lt;b&gt;&amp;c · image-keeper-dockerd'; hasnt '<lt;'
echo "ok: html escaping"
settings; quiet
TG_API_URL=http://127.0.0.1:9 KEEP_DIR=/nonexistent $IK test >/dev/null || fail "the environment changed the settings"
has "✅ image-keeper-dockerd works"
echo "ok: settings are only read"

# --- settings that others can write to are ignored · настройки, которые могут менять другие, не читаются ---
settings; chmod 666 "$tmp/settings"
out=$($IK test 2>&1 || true)
[[ "$out" == *"is ignored"* && "$out" == *"not set up"* ]] || fail "unsafe settings were read: $out"
settings
echo "ok: unsafe settings"

# --- status, test, version · команды status, test, version ---
$IK status >/dev/null || { $IK status; fail "status: every copy is up to date, exit must be 0"; }
image localhost/web:1 12
if $IK status >/dev/null; then fail "status: an old copy, exit must be 1"; fi
quiet; $IK test >/dev/null; has "✅ image-keeper-dockerd works"
grep -q '^image-keeper-dockerd [0-9]' <<<"$($IK version)" || fail "version"
echo "ok: status, test, version"

echo "host script: all tests passed"
