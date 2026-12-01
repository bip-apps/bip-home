# shellcheck shell=bash
# bip-home: BipPlay (video app server).

bipplay_auth_header() { printf 'Authorization: Bearer %s' "$(secret_get BIPPLAY_TOKEN)"; }

bipplay_wait() {
  say "  Waiting for BipPlay (the first start can take a few minutes)..."
  if wait_http "http://127.0.0.1:${CONF_PORT_BIPPLAY}/health" "${1:-600}" "$(bipplay_auth_header)"; then
    ok "BipPlay is running."
  else
    bad "BipPlay didn't answer. Look at: bip logs bipplay"; return 1
  fi
}

bipplay_healthy() {
  http GET "http://127.0.0.1:${CONF_PORT_BIPPLAY}/health" "" "$(bipplay_auth_header)"
  case "$HTTP_CODE" in 2*) return 0 ;; esac; return 1
}

# bip pair [lan|tailscale|domain] : a one-time QR code + 8-letter code to connect a phone or TV.
# Home Wi-Fi links also carry the certificate fingerprint (&fp=<sha256 hex>) for the app to pin.
cmd_pair() {
  has_app bipplay || die "BipPlay isn't installed here."
  local mode="${1:-$(best_play_mode)}" url fp=""
  [ "$mode" = home ] && mode=lan
  [ -n "$mode" ] || die "No access is set up yet: bip access add tailscale (or lan)."
  has_access "$mode" || die "'$mode' access is not on (see: bip access list)."
  url="$(url_play "$mode")"
  [ -n "$url" ] || die "No BipPlay address for '$mode'."
  [ "$mode" = lan ] && fp="$(lan_cert_fp)"
  container_running "$(cname bipplay)" || die "BipPlay isn't running (bip status)."
  docker exec -i "$(cname bipplay)" python - "$url" "$fp" "${BIP_EMIT:-0}" <<'PY'
import os, sys
from bipplay_server.pairing import PairingCodes, pair_link, pretty
url, fp, emit = sys.argv[1], sys.argv[2], sys.argv[3] == "1"
codes = PairingCodes(os.path.join(os.environ.get("BIPPLAY_DATA", "/data"), "pair-codes.json"))
code, ttl = codes.create()
link = pair_link(url, code) + (f"&fp={fp}" if fp else "")
if emit:  # for the admin page (bip web), which draws its own QR code
    print(f"::bip:: pair_link={link}\n::bip:: pair_code={pretty(code)}\n::bip:: pair_url={url}\n::bip:: pair_minutes={ttl // 60}")
try:
    if emit:
        raise ImportError
    import qrcode
    qr = qrcode.QRCode(border=2, error_correction=qrcode.constants.ERROR_CORRECT_M)
    qr.add_data(link)
    qr.print_ascii(invert=True)
except ImportError:
    pass
print("\nPhone: scan this with the camera (or BipPlay > Settings > Home server > Scan QR code), then tap Join.")
print(f"TV: BipPlay > Settings > Home server: address {url}  token {pretty(code)}")
print(f"Valid {ttl // 60} minutes, once. Run `bip pair` again for each device.  Link: {link}")
if fp:
    print("Home Wi-Fi: this link carries the server's certificate fingerprint; it needs a BipPlay app")
    print("version that supports certificate pinning (see README, 'Home Wi-Fi only').")
PY
}
