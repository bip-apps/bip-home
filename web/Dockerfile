# bip-home admin page: a small, unprivileged image (Python standard library + qrencode).
# Built on your computer by `bip web`. It gets no Docker socket and no settings or secrets: it asks
# the host helper (runner.py) to run `bip` commands. See docs/web.md.
ARG PYTHON_IMAGE=python:3.13-alpine
FROM ${PYTHON_IMAGE}
RUN apk add --no-cache libqrencode-tools \
 && adduser -D -H -u 10790 -s /sbin/nologin bipweb \
 && mkdir -p /data /run/bip
COPY app/ /app/
ENV PYTHONDONTWRITEBYTECODE=1 PYTHONUNBUFFERED=1
USER 10790:10790
EXPOSE 8090
HEALTHCHECK --interval=60s --timeout=5s --retries=3 CMD ["python", "-c", "import urllib.request,sys;urllib.request.urlopen(urllib.request.Request('http://127.0.0.1:8090/api/me'),timeout=4)"]
CMD ["python", "-I", "/app/server.py"]
