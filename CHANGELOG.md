# Changelog

## 1.0.2 — 2026-12-30

- Fix: a compose file or a folder that could not be read (a broken link, no permission, a missing mount) was treated as
  one that names no images, and the copies of its images were deleted. The service now remembers which file each copy
  comes from (`sources.json` next to the copies) and keeps the copy while that file can't be read. An unreadable data folder
  next to a compose file does not stop the cleanup of other copies. Reported in #7.
- An unreadable file or folder is logged once, not in every pass.
- README: banner, local badges, a diagram, example messages and terminal pictures (`docs/`, rendered by `tools/render-images.sh`).
- README: the English and Russian parts match, explanations moved out of the code blocks, long paragraphs split.

## 1.0.1 — 2026-12-28

- Published images carry a signed build provenance attestation; the README shows how to check it.
- Test fix (no change in how the service works).

## 1.0.0 — 2026-12-27

First public version: [image-keeper](https://github.com/play4cake/image-keeper) 1.0.1 for Docker Engine
instead of Podman Quadlet.

- The service (Python 3.13 on Alpine) keeps a local image when it matches `KEEP_REGEX` and something needs
  it: an `image:` line in a compose file under `COMPOSE_ROOT` (`/opt` by default, three levels deep, hidden
  folders and `node_modules`/`vendor` skipped), a container (also a stopped one), or `KEEP_IMAGES`. Every
  minute it saves a copy (`docker save` through the API, `zstd`) of each kept image whose ID changed, and
  writes the image name next to the copy (`.name`). Names are compared as Docker lists them: no tag means
  `:latest`, `docker.io/library/` is dropped. `image:` values with variables are skipped.
- Its own read-only proxy to the Docker socket, a second container from the same image without a network:
  only `GET` of the list of images, the list of containers (`containers/json?all=1`), `save` of one image,
  `_ping` and `version`. Everything else gets 403.
- The host script `image-keeper-dockerd` loads a lost image back: `ensure --all` (from
  `image-keeper-dockerd-restore.timer`, 30 s after boot and every minute), `ensure --compose <dir>` and
  `ensure <image>…` for `ExecStartPre=` of your units, `status`, `test`. A copy is loaded only if the
  archive holds exactly the expected image under exactly that name: the classic `docker save` format and
  the OCI layout of the containerd image store (Docker 29) are both checked, extra tags, links and
  unknown files are refused.
- `compose.yaml` for the two containers, `install.sh` (build, `docker compose up --wait`, host script,
  timer; `--uninstall`), an example unit `docker-compose@.service` for a compose project.
- Telegram messages (♻️ loaded from the copy, ❌ missing, ⚠️ problems of the service, ✅ fixed), shared
  settings with container-notify, `/health` and Prometheus `/metrics` on port 9890 (not published).
- The image of each release is published to `ghcr.io/play4cake/image-keeper-dockerd` (`.github/workflows/image.yml`:
  the tests run in the build, its own layers are checked for secrets); `compose.yaml` takes it with `IK_IMAGE`.
- CI: ShellCheck, unit tests, the host script against a fake docker, `systemd-analyze verify`,
  `docker compose config`, a secrets audit, and the whole chain on real Docker with `install.sh`.
