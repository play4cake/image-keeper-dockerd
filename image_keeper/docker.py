"""EN: The Docker Engine API, read only: the list of images, the images of the containers, "docker save".

  Three GET requests are all we need, so the image-keeper proxy (proxy.py) passes on nothing else:
    GET /images/json             every image with its ID and tags
    GET /containers/json?all=1   every container (also stopped ones) with the image it was made from
    GET /images/{name}/get       an archive of the image, with its tag inside
RU: Docker Engine API, только чтение: список образов, образы контейнеров, "docker save".

  Нужны всего три запроса GET, поэтому прокси image-keeper (proxy.py) не пропускает ничего другого:
    GET /images/json             все образы с их ID и тегами
    GET /containers/json?all=1   все контейнеры (и остановленные) с образом, из которого они созданы
    GET /images/{name}/get       архив образа, с тегом внутри
"""

import http.client
import json
import re
import socket
import urllib.parse

CHUNK = 1024 * 1024
_HEX_ID = re.compile(r"^(sha256:)?[0-9a-f]{12,64}$")


class ApiError(Exception):
    pass


class _UnixConnection(http.client.HTTPConnection):
    def __init__(self, path, timeout):
        super().__init__("localhost", timeout=timeout)
        self._path = path

    def connect(self):
        sock = socket.socket(socket.AF_UNIX, socket.SOCK_STREAM)
        sock.settimeout(self.timeout)
        sock.connect(self._path)
        self.sock = sock


class Api:
    """EN: url: unix:///proxy/docker.sock (the image-keeper proxy) or http://host:port.

      timeout: for the lists; save_timeout: for "save", which can take minutes for a big image.
    RU: url: unix:///proxy/docker.sock (прокси image-keeper) или http://host:port.

      timeout: для списков; save_timeout: для "save", который для большого образа может идти минуты.
    """

    def __init__(self, url, timeout=60, save_timeout=None):
        self.url = url
        self.timeout = timeout
        self.save_timeout = save_timeout or timeout
        parsed = urllib.parse.urlsplit(url)
        self._scheme = parsed.scheme
        if parsed.scheme == "unix":
            self._path = parsed.path
        elif parsed.scheme == "http":
            self._host = parsed.hostname or "localhost"
            self._port = parsed.port or 80
        else:
            raise ValueError("DOCKER_API must start with http:// or unix://")

    def _connection(self, timeout):
        if self._scheme == "unix":
            return _UnixConnection(self._path, timeout)
        return http.client.HTTPConnection(self._host, self._port, timeout=timeout)

    def _get(self, path, timeout=None):
        conn = self._connection(timeout or self.timeout)
        try:
            conn.request("GET", path, headers={"Accept": "*/*"})
            resp = conn.getresponse()
        except (OSError, http.client.HTTPException) as exc:
            conn.close()
            raise ApiError(f"Docker API {self.url} can't be reached: {exc.__class__.__name__}: {exc}") from None
        if resp.status != 200:
            body = resp.read(300).decode("utf-8", "replace").strip()
            conn.close()
            raise ApiError(f"Docker API: GET {path.split('?')[0]} -> HTTP {resp.status} {body}")
        return conn, resp

    def _json(self, path):
        conn, resp = self._get(path)
        try:
            return json.loads(resp.read().decode("utf-8"))
        except (ValueError, OSError, http.client.HTTPException) as exc:
            raise ApiError(f"Docker API: a broken answer to {path.split('?')[0]} ({exc.__class__.__name__})") from None
        finally:
            conn.close()

    def ping(self):
        """EN: True if the API answers /_ping (through the proxy: the proxy and Docker both work).
        RU: True, если API отвечает на /_ping (через прокси: работают и прокси, и Docker).
        """
        try:
            conn, resp = self._get("/_ping")
        except ApiError:
            return False
        try:
            return resp.read(64).strip() == b"OK"
        except (OSError, http.client.HTTPException):
            return False
        finally:
            conn.close()

    def images(self):
        """EN: {tag: image ID without "sha256:"} for every tagged image.
        RU: {тег: ID образа без "sha256:"} для каждого образа с тегом.
        """
        data = self._json("/images/json")
        tags = {}
        for image in data if isinstance(data, list) else []:
            image_id = str(image.get("Id") or image.get("ID") or "")
            if image_id.startswith("sha256:"):
                image_id = image_id[len("sha256:"):]
            for tag in image.get("RepoTags") or []:
                if tag and tag != "<none>:<none>":
                    tags[tag] = image_id
        return tags

    def container_images(self):
        """EN: The image names the containers were made from (also stopped ones). A container whose tag
          now points to another image shows only an ID there: that one is skipped.
        RU: Имена образов, из которых созданы контейнеры (и остановленные). Если тег контейнера
          теперь указывает на другой образ, там виден только ID: такой пропускаем.
        """
        data = self._json("/containers/json?all=1")
        names = set()
        for container in data if isinstance(data, list) else []:
            name = str(container.get("Image") or "")
            if name and not _HEX_ID.match(name):
                names.add(name)
        return sorted(names)

    def export(self, name, out, beat=None):
        """EN: Write "docker save" of one image to the file object out; returns the number of bytes.
        RU: Записать "docker save" одного образа в файловый объект out; возвращает число байт.
        """
        quoted = urllib.parse.quote(name, safe="/:@")
        conn, resp = self._get(f"/images/{quoted}/get", timeout=self.save_timeout)
        total = 0
        try:
            while True:
                chunk = resp.read(CHUNK)
                if not chunk:
                    break
                out.write(chunk)
                total += len(chunk)
                if beat:
                    beat()
        except (OSError, http.client.HTTPException) as exc:
            raise ApiError(f"Docker API: the download of {name} broke off ({exc.__class__.__name__})") from None
        finally:
            conn.close()
        if total == 0:
            raise ApiError(f"Docker API: an empty archive for {name}")
        return total
