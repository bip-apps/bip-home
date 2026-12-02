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
# bip invite's QR link: ours unless the server's points at the same address; fp only for Home Wi-Fi.
(
  for f in common compose access bipplay bippic invite; do . "$here/lib/$f.sh"; done
  s="https%3A%2F%2Fh.example.ts.net"
  [ "$(invite_link "" "bippic://join?s=$s&c=abc" "")" = "bippic://join?s=$s&c=abc" ]
  [ "$(invite_link "" "bippic://join?s=$s&c=abc" "ff")" = "bippic://join?s=$s&c=abc&fp=ff" ]
  [ "$(invite_link "bipplay://invite?c=abc&s=$s&k=kid&fp=00" "bipplay://invite?c=abc&s=$s" "")" = "bipplay://invite?c=abc&s=$s&k=kid" ]
  [ "$(invite_link "bipplay://invite?c=abc&s=https%3A%2F%2Fother" "bipplay://invite?c=abc&s=$s" "")" = "bipplay://invite?c=abc&s=$s" ]
  echo "ok   invite links"
) || { echo "FAIL invite links"; fails=$((fails + 1)); }
for apps in "bipplay" "bippic" "bipplay bippic"; do
  for access in "lan" "tailscale" "domain" "lan tailscale domain"; do
    d="$tmp/$(echo "$apps-$access" | tr ' ' '_')"; mkdir -p "$d"
    (
      export BIP_HOME="$d"
      for f in common compose access bipplay bippic invite backup update doctor web; do . "$here/lib/$f.sh"; done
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
      # Home Wi-Fi fingerprint in the servers' env: set with lan access, empty without.
      fp="$(lan_cert_fp)"; [ "${#fp}" = 64 ] || { echo "bad fingerprint"; exit 1; }
      for e in "$d/run/bipplay.env:BIPPLAY" "$d/run/bippic.env:BIPPIC"; do
        [ -f "${e%%:*}" ] || continue
        want=""; has_access lan && want="$fp"
        grep -qx "${e##*:}_TLS_FINGERPRINT=$want" "${e%%:*}" || { echo "${e##*:}_TLS_FINGERPRINT wrong"; exit 1; }
      done
      # Circle invites: only with both apps; one token (64 hex) in both env files, kept when
      # rendering again; BipPic reaches BipPlay by container name on the private network.
      # (Values are compared, never printed.)
      t1="$(sed -n 's/^BIPPIC_BIPPLAY_INVITE_TOKEN=//p' "$d/run/bippic.env" 2>/dev/null)"
      t2="$(sed -n 's/^BIPPLAY_INVITE_PAGE_TOKEN=//p' "$d/run/bipplay.env" 2>/dev/null)"
      if has_circle; then
        [ "${#t1}" = 64 ] && [ "$t1" = "$t2" ] && [ "$t1" = "$(secret_get CIRCLE_INVITE_TOKEN)" ] || { echo "circle token wrong"; exit 1; }
        grep -qx "BIPPIC_BIPPLAY_URL=http://biprendertest-bipplay:8787" "$d/run/bippic.env" || { echo "BIPPIC_BIPPLAY_URL wrong"; exit 1; }
        grep -qx "BIPPLAY_BIPPIC_URL=http://biprendertest-bippic:8790" "$d/run/bipplay.env" || { echo "BIPPLAY_BIPPIC_URL wrong"; exit 1; }
        want=""; [ -n "$(passkey_mode)" ] && want="$(url_photos "$(passkey_mode)")"
        grep -qx "BIPPLAY_INVITE_PAGE_URL=$want" "$d/run/bipplay.env" || { echo "BIPPLAY_INVITE_PAGE_URL wrong"; exit 1; }
        grep -q "^BIPPLAY_PUBLIC_URL=https://" "$d/run/bipplay.env" || { echo "BIPPLAY_PUBLIC_URL missing"; exit 1; }
        # The BipPic family address the BipPlay env points at is the one BipPic itself announces.
        if [ -n "$want" ]; then grep -qx "BIPPIC_PUBLIC_URL=$want" "$d/run/bippic.env" || { echo "photo addresses differ"; exit 1; }; fi
        [ -z "$(update_settings)" ] || { echo "rendering again changed the env files"; exit 1; }
        [ "$(sed -n 's/^BIPPIC_BIPPLAY_INVITE_TOKEN=//p' "$d/run/bippic.env")" = "$t1" ] || { echo "circle token rotated"; exit 1; }
        # An install from before circle invites: `bip update` adds the settings (reported as changed).
        sed -i '/^BIPPIC_BIPPLAY_/d' "$d/run/bippic.env"; sed -i '/^BIPPLAY_INVITE_PAGE_/d;/^BIPPLAY_BIPPIC_URL=/d' "$d/run/bipplay.env"
        [ "$(update_settings)" = " bippic bipplay" ] || { echo "update didn't add the circle settings"; exit 1; }
        [ "$(sed -n 's/^BIPPLAY_INVITE_PAGE_TOKEN=//p' "$d/run/bipplay.env")" = "$t1" ] || { echo "circle token rotated on update"; exit 1; }
      else
        [ -z "$t1$t2" ] && [ -z "$(secret_get CIRCLE_INVITE_TOKEN)" ] || { echo "circle settings with one app"; exit 1; }
      fi
      echo "ok   apps=[$apps] access=[$access] services: $(docker compose -f "$d/docker-compose.yml" config --services | tr '\n' ' ')"
    ) || { echo "FAIL apps=[$apps] access=[$access]"; fails=$((fails + 1)); }
  done
done
[ "$fails" = 0 ] && echo "All combinations render and validate." || { echo "$fails failure(s)"; exit 1; }
