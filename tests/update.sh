#!/usr/bin/env bash
# shellcheck disable=SC1090,SC2034  # sources lib files by path; sets CONF_* read by those libs
# bip update's safety net for its own code: the real scripts pass the check, a broken copy doesn't (so a bad
# download is never run). Starts nothing. Usage: bash tests/update.sh
set -Eeuo pipefail
here="$(cd "$(dirname "$0")/.." && pwd)"
tmp="$(mktemp -d)"; trap 'rm -rf "$tmp"' EXIT
export NO_COLOR=1 BIP_HOME="$tmp/home" BIP_NO_CRON=1
for f in common update; do . "$here/lib/$f.sh"; done
fails=0
self_scripts_ok "$here" && echo "ok   the current scripts pass" || { echo "FAIL the current scripts"; fails=$((fails + 1)); }
mkdir -p "$tmp/copy"; cp -r "$here/bin" "$here/lib" "$here/install.sh" "$tmp/copy/"
printf 'if then fi (\n' >>"$tmp/copy/lib/backup.sh"
if self_scripts_ok "$tmp/copy" 2>/dev/null; then echo "FAIL a broken script was accepted"; fails=$((fails + 1))
else echo "ok   a broken script is refused"; fi
conf_defaults
[ "$CONF_AUTO_UPDATE" = weekly ] && echo "ok   automatic updates are on by default" \
  || { echo "FAIL default auto-update: $CONF_AUTO_UPDATE"; fails=$((fails + 1)); }
exit "$fails"
