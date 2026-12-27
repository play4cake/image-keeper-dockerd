# Security policy

## What this project touches

- **The service** talks to Docker only through its own proxy (`python -m image_keeper proxy`, a second
  container from the same image). The proxy passes on five requests: `GET /images/json`,
  `GET /containers/json?all=1`, `GET /images/<name>/get` (`save` of one image), `GET /_ping` and
  `GET /version`. Container details, events, search, `POST` (also `load`), `DELETE` and exec get 403 and
  never reach Docker, so the service can read images but can't start, stop, change, load or delete
  anything. The request that goes to Docker is built anew from the checked path; the client's headers
  are dropped.
- **The list of containers** (`/containers/json?all=1`) gives names, images, labels, ports, mounts and
  network addresses of every container, but not their environment or settings (that is
  `/containers/<id>/json`, which the proxy refuses).
- **The proxy** has no network at all. It listens on a unix socket (`600`, root) in the volume `proxy`
  of the compose project, which only the service mounts, read only. Nothing on the host network can
  reach it. The proxy itself has the Docker socket, and with it everything Docker can do (root on the
  host): it is the part to keep small, and it is about 150 lines of Python in `image_keeper/proxy.py`.
- **Both containers** are root inside, but with all capabilities dropped, `no-new-privileges`, a
  read-only root file system and memory and process limits. SELinux separation is off for both
  (`label=disable`): the proxy has to connect to the Docker socket, and the service reads your compose
  folder without relabeling it.
- **The service** can read every compose file under `COMPOSE_ROOT` (with whatever is in them, such as
  passwords in `environment:`) and, through the proxy, every image. It has a network to reach Telegram.
  If it were taken over, that is what could leak. It writes only to `/var/lib/image-keeper-dockerd`.
- **Port 9890** (`/health`, `/metrics`) is not published; the host can open it on the container
  address. It gives counts and image names, no secrets.
- **The host script** (`/usr/local/sbin/image-keeper-dockerd`) runs as root from the restore timer
  every minute and from your own units. It only reads the copies and runs `docker load`, and only for
  names that match `KEEP_REGEX`, a strict name pattern and are not pinned by digest.
- **The copies folder can be written by the service.** So the host script trusts nothing in it: a copy
  is unpacked into a folder only root can open, and loaded only if every file in the archive is one
  `docker save` writes, `manifest.json` has exactly that form and holds exactly one image under exactly
  the asked name, and `index.json` and `repositories` (if there) name nothing else (otherwise
  `docker load` would also tag any other name in them). JSON escapes and non-ASCII are refused, so no
  key can hide under another spelling. A link in place of a copy is not followed. The outbox for late
  messages is written from inside the real folder and never over an existing file. The host script
  keeps its alert state in `/run/image-keeper-dockerd`, which only root can write to.
  What is left: whoever can write to `/var/lib/image-keeper-dockerd` chooses what a missing local image
  is replaced with, under its own name. Only root and the service can write there. That is why the
  service itself can't load images: the load is done by root on the host, after the check.
- **The settings files** are read as plain `KEY=value` lines, the way `docker --env-file` reads them:
  nothing in them is run, the host script takes only its own keys and ignores its environment. A file
  that is not owned by root, or that the group or others can write to, is ignored.
- The bot token goes to `curl` through stdin (not the command line) and is never written to a log.
  Telegram is the only address the service connects to; `TG_API_URL` can point to your own Bot API server.
- Everything that comes from image names is HTML-escaped before it goes into a message.

## What the copies give away

A copy is the whole image: anything that was built into it (files, environment, history) is in the copy.
The copies folder is `700 root`; keep it out of backups that other people can read, or treat those
backups like the images themselves.

## Reporting a vulnerability

Please use GitHub's private reporting: **Security → Report a vulnerability** on this repository.
Do not open a public issue for security problems. You can expect a first answer within a week.

## Supported versions

Only the latest release.
