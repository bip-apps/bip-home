#!/usr/bin/env bash
# shellcheck disable=SC1090,SC2034  # sources lib files by path; sets CONF_* read by those libs
# Renders docker-compose.yml + Caddyfile for every apps/access combination into a temporary folder
# and checks them with `docker compose config` and `caddy validate`. Starts nothing (only throwaway
# `docker run --rm` of the Caddy image for validation). Usage: bash tests/render.sh
set -Eeuo pipefail
here="$(cd "$(dirname "$0")/.." && pwd)"
tmp="$(mktemp -d)"; trap 'rm -rf "$tmp"' EXIT
export NO_COLOR=1 BIP_NO_TAILSCALE=1 BIP_NO_CRON=1 BIP_EMAIL=test@example.org BIP_TZ=UTC
export BIP_TS_NAME=host.example.ts.net BIP_LAN_IP=192.0.2.10 BIP_DOMAIN_PHOTOS=photos.example.org
export BIP_DOMAIN_AUTH=auth.example.org BIP_DOMAIN_PLAY=play.example.org BIP_PROJECT=biprendertest BIP_PREFIX=biprendertest-
fails=0
for apps in "bipplay" "bippic" "bipplay bippic"; do
  for access in "lan" "tailscale" "domain" "lan tailscale domain"; do
    d="$tmp/$(echo "$apps-$access" | tr ' ' '_')"; mkdir -p "$d"
    (
      export BIP_HOME="$d"
      for f in common compose access bipplay bippic backup update doctor; do . "$here/lib/$f.sh"; done
      conf_load; CONF_APPS="$apps"; CONF_ACCESS="$access"; BIP_UID="$(id -u)"
      mkdir -p "$d/src/BipPlay/server" "$d/src/BipPic/server" "$d/certs"
      secret_set IMMICH_API_KEY dummy-key-for-render-test
      secret_set CF_TUNNEL_TOKEN eyJhIjoidGVzdCJ9
      openssl req -x509 -newkey ec -pkeyopt ec_paramgen_curve:prime256v1 -nodes -days 1 -subj /CN=t \
        -keyout "$d/certs/lan.key" -out "$d/certs/lan.crt" >/dev/null 2>&1
      render_all
      docker compose -f "$d/docker-compose.yml" config -q
      if [ -f "$d/run/Caddyfile" ]; then
        docker run --rm -v "$d/run/Caddyfile:/etc/caddy/Caddyfile:ro" -v "$d/certs:/certs:ro" "$CADDY_IMAGE" \
          caddy validate --config /etc/caddy/Caddyfile --adapter caddyfile >/dev/null 2>&1 \
          || { echo "Caddyfile invalid:"; cat "$d/run/Caddyfile"; exit 1; }
      fi
      grep -q '0.0.0.0' "$d/docker-compose.yml" && { echo "0.0.0.0 found"; exit 1; }
      echo "ok   apps=[$apps] access=[$access] services: $(docker compose -f "$d/docker-compose.yml" config --services | tr '\n' ' ')"
    ) || { echo "FAIL apps=[$apps] access=[$access]"; fails=$((fails + 1)); }
  done
done
[ "$fails" = 0 ] && echo "All combinations render and validate." || { echo "$fails failure(s)"; exit 1; }
