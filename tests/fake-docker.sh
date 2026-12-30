#!/usr/bin/env bash
# EN: A fake docker for the tests: an image is a file in $FAKE_STORE that holds its ID.
#   Only what the host script uses: image inspect --format '{{.Id}}' IMAGE / load -q -i ARCHIVE.
#   An archive is a real tar as docker save writes it; the ID is the hex of "Config" in manifest.json.
#   Like the real docker load, it tags every name it finds: RepoTags in manifest.json, the name
#   annotations in index.json and the names in repositories, and it reads keys without regard to case
#   and with JSON escapes (as Go does), so a weak check in the host script shows up in the tests.
# RU: Поддельный docker для тестов: образ - это файл в $FAKE_STORE, в котором лежит его ID.
#   Только то, что использует скрипт на хосте: image inspect --format '{{.Id}}' IMAGE / load -q -i ARCHIVE.
#   Архив - настоящий tar, как его пишет docker save; ID - это hex из "Config" в manifest.json.
#   Как и настоящий docker load, ставит все имена, которые нашёл: RepoTags в manifest.json, аннотации
#   с именами в index.json и имена в repositories, и читает ключи без учёта регистра
#   и с JSON-последовательностями (как Go), поэтому слабая проверка в скрипте на хосте видна в тестах.
set -uo pipefail
store="${FAKE_STORE:?FAKE_STORE is not set}"
full() {
  local n="$1" p
  for p in docker.io/library/ docker.io/; do [[ "$n" == "$p"* ]] && { n="${n#"$p"}"; break; }; done
  if [[ "${n##*/}" == *:* ]]; then printf '%s' "$n"; else printf '%s:latest' "$n"; fi
}
file() { local s; s=$(full "$1"); s="${s//\//%}"; printf '%s/%s' "$store" "${s//:/^}"; }

case "${1:-} ${2:-}" in
  "image inspect")
    img="${!#}"
    [[ -f "$(file "$img")" ]] || { echo "Error: No such image: $img" >&2; exit 1; }
    printf 'sha256:%s\n' "$(cat "$(file "$img")")" ;;
  load*)
    shift; in=""
    while (( $# )); do case "$1" in -i) in="$2"; shift 2 ;; *) shift ;; esac; done
    [[ -f "$in" ]] || { echo "Error: no archive" >&2; exit 1; }
    out=$(python3 - "$in" <<'EOF'
import json, sys, tarfile
names, ident = [], None
with tarfile.open(sys.argv[1]) as tar:
    files = {m.name.lstrip("./"): m for m in tar.getmembers() if m.isfile()}
    def read(name):
        m = files.get(name)
        return json.loads(tar.extractfile(m).read()) if m else None
    for item in read("manifest.json") or []:
        for key, value in item.items():
            if key.lower() == "repotags":
                names += value
            if key.lower() == "config":
                ident = value.rsplit("/", 1)[-1].split(".")[0]
    for m in (read("index.json") or {}).get("manifests", []):
        for key, value in (m.get("annotations") or {}).items():
            if key.lower() in ("io.containerd.image.name", "org.opencontainers.image.ref.name") and "/" in value:
                names.append(value)
    for repo, tags in (read("repositories") or {}).items():
        names += [f"{repo}:{tag}" for tag in tags]
if not ident:
    sys.exit(1)
print(ident)
print("\n".join(names))
EOF
) || { echo "Error: bad archive" >&2; exit 1; }
    id=$(head -n1 <<<"$out")
    while IFS= read -r img; do
      [[ -n "$img" ]] || continue
      printf '%s\n' "$id" > "$(file "$img")"
      echo "Loaded image: $img"
    done < <(tail -n +2 <<<"$out") ;;
  *)
    echo "fake docker: not supported: $*" >&2; exit 1 ;;
esac
