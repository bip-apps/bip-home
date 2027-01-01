#!/usr/bin/env bash
# Build only a *file-backed* x86-64 development VM on a disposable CI runner.
# No disk, block device, mount, network interface, or host service is modified.
set -Eeuo pipefail
cd "$(dirname "$0")/.."
die() { printf 'Bip OS image build: %s\n' "$*" >&2; exit 1; }
[ "${GITHUB_ACTIONS:-}" = true ] && [ "${RUNNER_OS:-}" = Linux ] || die "Use the disposable GitHub Linux runner, not your home server."
[ "$(uname -m)" = x86_64 ] || die "This pilot is amd64 only."
[ "$#" -eq 1 ] || die "Usage: tools/build-bip-os-vm.sh NEW_OUTPUT_DIRECTORY"
out="$1"
[ "${out:0:1}" = / ] && [ ! -e "$out" ] && [ ! -L "$out" ] || die "Output must be a new absolute directory."
for required in curl gpg gpgv qemu-img virt-customize dpkg-deb python3; do command -v "$required" >/dev/null || die "Missing $required"; done
rev="$(git rev-parse --verify HEAD^{commit})"
test -z "$(git status --porcelain --untracked-files=no)" || die "Build only from an unchanged committed checkout."
mkdir -m 700 "$out"
work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT
# Exact published vendor release; the digest was verified from its signed manifest.
mapfile -t base < <(python3 - <<'PY'
import json
p=json.load(open("box/os/profile.json"))["base"]
assert p["release"]=="24.04 LTS" and p["distribution"]=="Ubuntu Server"
for key in ("base_image_url","base_image_digest","signing_fingerprint"):
    print(p[key])
PY
)
url="${base[0]}"
digest="${base[1]}"
fingerprint="${base[2]}"
[[ "$url" =~ ^https://cloud-images\.ubuntu\.com/releases/noble/release-[0-9]{8}/ubuntu-24\.04-server-cloudimg-amd64\.img$ ]] || die "Unexpected base URL."
[[ "$digest" =~ ^[0-9a-f]{64}$ ]] || die "A pinned digest is required."
[ "$fingerprint" = D2EB44626FDDC30B513D5BB71A5D6C4C7DB87C81 ] || die "Unexpected published signing key."
origin="${url%/*}"; filename="${url##*/}"
curl --fail --silent --show-error --retry 3 --max-time 60 "$origin/SHA256SUMS" -o "$work/SHA256SUMS"
curl --fail --silent --show-error --retry 3 --max-time 60 "$origin/SHA256SUMS.gpg" -o "$work/SHA256SUMS.gpg"
curl --fail --silent --show-error --retry 3 --max-time 60 "https://keyserver.ubuntu.com/pks/lookup?op=get&search=0x$fingerprint" -o "$work/key.asc"
mkdir -m 700 "$work/gnupg"
gpg --batch --homedir "$work/gnupg" --import "$work/key.asc"
gpg --batch --homedir "$work/gnupg" --export "$fingerprint" > "$work/key.gpg"
test -s "$work/key.gpg" || die "Signing key unavailable."
gpgv --status-fd 1 --keyring "$work/key.gpg" "$work/SHA256SUMS.gpg" "$work/SHA256SUMS" > "$work/signature.status"
grep -Fq "[GNUPG:] VALIDSIG $fingerprint " "$work/signature.status" || die "Wrong checksum signer."
python3 - "$work/SHA256SUMS" "$filename" "$digest" <<'PY'
import pathlib,sys
lines=pathlib.Path(sys.argv[1]).read_text().splitlines()
matches=[l.split(maxsplit=1)[0] for l in lines if len(l.split(maxsplit=1))==2 and l.split(maxsplit=1)[1].lstrip("* ")==sys.argv[2]]
if matches != [sys.argv[3]]:
    raise SystemExit("Pinned SHA-256 does not match the unique signed manifest entry.")
PY
echo "Canonical manifest signature and pinned SHA-256 verified."
curl --fail --silent --show-error --retry 3 --max-time 720 "$url" -o "$work/$filename"
printf '%s  %s\n' "$digest" "$work/$filename" | sha256sum --check --strict
qemu-img info --output=json "$work/$filename" > "$work/base-info.json"
python3 - "$work/base-info.json" <<'PY'
import json,sys
i=json.load(open(sys.argv[1]))
assert i["format"]=="qcow2" and not i.get("backing-filename") and 0<i["virtual-size"]<=64*1024**3
PY
# Do not install the unsigned development Home package. Stage it for inspection
# and a future owner-authorized setup; this image cannot run its installer.
mkdir "$work/packages" "$work/bip-os"
tools/build-desktop-deb.sh "$rev" "$work/packages"
deb=("$work/packages"/*.deb)
[ "${#deb[@]}" = 1 ] && test -f "${deb[0]}" || die "Expected one package."
cp "${deb[0]}" "$work/bip-os/bip-home-setup.deb"
git show "$rev:box/os/identity.py" > "$work/bip-os/identity.py"
git show "$rev:box/os/claim_service.py" > "$work/bip-os/claim_service.py"
git show "$rev:box/os/first_boot.py" > "$work/bip-os/first_boot.py"
git show "$rev:box/os/bip-box-first-boot.service" > "$work/bip-os/bip-box-first-boot.service"
git show "$rev:box/os/profile.json" > "$work/bip-os/profile.json"
git show "$rev:docs/bip-os.md" > "$work/bip-os/README.md"
git show "$rev:box/os/vm-boot-check.sh" > "$work/bip-os/boot-check.sh"
git show "$rev:box/os/bip-os-boot-check.service" > "$work/bip-os/bip-os-boot-check.service"
python3 - "$work/bip-os/build.json" "$rev" "$digest" "$url" <<'PY'
import json,sys
json.dump(dict(product="Bip OS",stage="UNSIGNED-DEVELOPMENT-VM",source_commit=sys.argv[2],base_sha256=sys.argv[3],base_url=sys.argv[4],personalized=False,payload_installed=False),open(sys.argv[1],"w"),indent=2)
PY
(cd "$work/bip-os"; sha256sum bip-home-setup.deb identity.py claim_service.py first_boot.py bip-box-first-boot.service profile.json README.md boot-check.sh bip-os-boot-check.service build.json > SHA256SUMS)
qemu-img convert -f qcow2 -O qcow2 "$work/$filename" "$work/working.qcow2"
test -f "$work/working.qcow2" && test ! -L "$work/working.qcow2" || die "Not a regular image file."
# Root used ONLY by guestfs on the disposable runner for access to its own
# appliance kernel. The guest command runs inside the offline FILE image.
# Its network is disabled throughout customization.
sudo env LIBGUESTFS_BACKEND=direct virt-customize --no-network --format qcow2 -a "$work/working.qcow2" \
  --copy-in "$work/bip-os:/opt" --run box/os/vm-customize-guest.sh
sudo chown "$(id -u):$(id -g)" "$work/working.qcow2"
qemu-img check "$work/working.qcow2"
qemu-img convert -c -f qcow2 -O qcow2 "$work/working.qcow2" "$out/BipOS-amd64-DEV-VM.qcow2"
qemu-img check "$out/BipOS-amd64-DEV-VM.qcow2"
cp "$work/bip-os/build.json" "$out/build.json"
cp "$work/signature.status" "$out/base-signature.status"
cp "$work/SHA256SUMS" "$out/vendor-SHA256SUMS"
cp "$work/SHA256SUMS.gpg" "$out/vendor-SHA256SUMS.gpg"
(cd "$out"; sha256sum BipOS-amd64-DEV-VM.qcow2 build.json base-signature.status vendor-SHA256SUMS vendor-SHA256SUMS.gpg > SHA256SUMS)
echo "Generic unsigned DEV image staged; boot acceptance is still required."
