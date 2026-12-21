#!/usr/bin/env bash
# Read-only fixed-path cache metadata tests. No APK download, signing key, or real Docker needed.
set -Eeuo pipefail
root="$(cd "$(dirname "$0")/.." && pwd)"
tmp="$(mktemp -d)"; trap 'rm -rf "$tmp"' EXIT
source "$root/lib/web.sh"
CONF_DATA_DIR="$tmp/data"
export CACHE_TEST_DATA="$tmp/playdata"
mkdir -p "$CONF_DATA_DIR/bippic/app" "$CACHE_TEST_DATA/updates" "$tmp/bin"
export PATH="$tmp/bin:$PATH"
cat >"$tmp/bin/docker" <<'MOCK'
#!/usr/bin/env bash
set -eu
[ "$1" = exec ] && [ "$2" = -i ] && [ "$3" = bip-bipplay ] && [ "$4" = python ] && [ "$5" = - ] && [ "$7" = /data ]
[ "${CACHE_TEST_OFFLINE:-0}" != 1 ] || exit 1
exec python3 - "$6" "$CACHE_TEST_DATA" "$8" "$9" "${10}" "${11}"
MOCK
chmod +x "$tmp/bin/docker"
cname() { printf 'bip-%s' "$1"; }
emit() { [ "$1" = app_cache ]; printf '%s\n' "$2"; }
check() {
  local key="$1" expected="$2" result
  result="$(web_apk_cache "$key")"
  python3 - "$key" "$expected" "$result" <<'PY'
import json,sys
key,expected,raw=sys.argv[1:]
d=json.loads(raw)
assert d["key"] == key and d["state"] == expected, (expected,d)
if expected == "cached":
    assert d["build"] > 0 and d["sizeBytes"] > 0 and d["version"]
else:
    assert set(d) == {"state","key"}, d
PY
  echo "ok   $key: $expected"
}
pic="$CONF_DATA_DIR/bippic/app"
check bippic-phone missing
printf 'fake apk' >"$pic/BipPic.apk"
check bippic-phone apk_only
printf '{"versionName":"0.11.0-preview","versionCode":200}' >"$pic/version.json"
check bippic-phone cached
rm "$pic/BipPic.apk"
check bippic-phone metadata_only
printf 'fake apk' >"$pic/BipPic.apk"
printf '{"versionName":"0.11.0","versionCode":true}' >"$pic/version.json"
check bippic-phone invalid
printf '{"versionName":"bad|\nname","versionCode":200}' >"$pic/version.json"
check bippic-phone invalid
rm "$pic/version.json"
printf '{"versionName":"0.11.0","versionCode":200}' >"$tmp/outside.json"
ln -s "$tmp/outside.json" "$pic/version.json"
check bippic-phone invalid
rm "$pic/version.json"
python3 -c 'print(" " * 5000)' >"$pic/version.json"
check bippic-phone invalid
check bipplay-phone missing
printf 'fake apk' >"$CACHE_TEST_DATA/updates/phone.apk"
printf '{"version":"0.26.0","build":"251"}' >"$CACHE_TEST_DATA/updates/phone.json"
check bipplay-phone cached
check bipplay-tv missing
printf 'fake apk' >"$CACHE_TEST_DATA/updates/tv.apk"
check bipplay-tv apk_only
printf '{"version":"0.26.0-preview","build":252}' >"$CACHE_TEST_DATA/updates/tv.json"
check bipplay-tv cached
export CACHE_TEST_OFFLINE=1
check bipplay-phone unknown
