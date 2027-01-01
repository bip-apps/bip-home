#!/usr/bin/env bash
# Reproducible archive of a specific committed tree. The digest must be distributed
# via a separately trusted release channel; a checksum next to an archive alone is not authorization.
set -euo pipefail
cd "$(dirname "$0")/.."
ref="${1:-HEAD}"
commit="$(git rev-parse --verify "$ref^{commit}")"
out="${2:?usage: tools/phone-bundle.sh COMMIT ABSOLUTE_OUTPUT_DIRECTORY}"
[ "${out:0:1}" = / ] && [ -d "$out" ] || { echo 'Use an existing absolute output directory'; exit 2; }
name="bip-home-phone-${commit:0:12}.tar.gz"
[ ! -e "$out/$name" ] && [ ! -L "$out/$name" ] && [ ! -e "$out/$name.sha256" ] && [ ! -L "$out/$name.sha256" ] || { echo 'Output exists'; exit 1; }
git archive --format=tar --prefix=bip-home/ "$commit" | gzip -n >"$out/$name"
(cd "$out"; sha256sum "$name" > "$name.sha256")
printf 'Commit: %s\n' "$commit"
cat "$out/$name.sha256"
