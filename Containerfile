# EN: image-keeper-dockerd: copies of the local Docker images your compose files and containers use.
#     docker build -t image-keeper-dockerd:1.0.2 -f Containerfile .
#   The tests run during the build: if they fail, there is no image.
# RU: image-keeper-dockerd: копии локальных образов Docker, которые используют ваши compose-файлы и контейнеры.
#     docker build -t image-keeper-dockerd:1.0.2 -f Containerfile .
#   Тесты идут во время сборки: если они не прошли, образа не будет.
FROM docker.io/library/python:3.13-alpine

RUN apk add --no-cache zstd tzdata

ENV PYTHONDONTWRITEBYTECODE=1 \
    PYTHONUNBUFFERED=1 \
    TZ=UTC

WORKDIR /app
COPY image_keeper ./image_keeper
COPY tests/test_keeper.py tests/test_proxy.py ./tests/
RUN python -m unittest discover -s tests -q && rm -rf tests

# EN: Root inside, but with no capabilities (compose drops them all): the copies folder belongs to root
#   on the host, and some compose files may be readable by root only.
# RU: Внутри root, но без привилегий (compose снимает все capabilities): папка копий на хосте
#   принадлежит root, а некоторые compose-файлы может читать только root.
EXPOSE 9890/tcp
VOLUME ["/data"]
HEALTHCHECK --interval=60s --timeout=10s --start-period=30s --retries=3 \
    CMD ["python", "-m", "image_keeper", "healthcheck"]
ENTRYPOINT ["python", "-m", "image_keeper"]
CMD ["run"]
