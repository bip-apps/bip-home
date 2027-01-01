#!/usr/bin/env bash
# Disposable CI, regular image files only. Never write a physical disk.
set -Eeuo pipefail
cd "$(dirname "$0")/.."
die() { echo "Bip OS USB build: $*" >&2; exit 1; }
[ "${GITHUB_ACTIONS:-}" = true ] && [ "${RUNNER_OS:-}" = Linux ] || die "Use disposable GitHub CI."
[ "$(uname -m)" = x86_64 ] || die "amd64 only."
[ "$#" -eq 1 ] || die "Specify a new absolute output directory."
out="$1"
[ "${out:0:1}" = / ] && [ ! -e "$out" ] && [ ! -L "$out" ] || die "Output must not exist."
for cmd in curl gpg gpgv xorriso python3 dpkg-deb; do command -v "$cmd" >/dev/null || die "Missing $cmd"; done
rev="$(git rev-parse --verify HEAD^{commit})"
test -z "$(git status --porcelain --untracked-files=no)" || die "Build a clean committed checkout."
mkdir -m 700 "$out"
work="$(mktemp -d)"; trap 'rm -rf "$work"' EXIT
mapfile -t base < <(python3 - <<'PY'
import json
p=json.load(open("box/os/usb-profile.json"))
assert p["architecture"]=="amd64" and p["unattended_install"] is False
for k in ("vendor_iso","vendor_manifest","vendor_sha256","vendor_signing_fingerprint"):
    print(p[k])
PY
)
url="${base[0]}"; manifest="${base[1]}"; digest="${base[2]}"; fingerprint="${base[3]}"
[[ "$url" =~ ^https://releases\.ubuntu\.com/24\.04\.[0-9]+/ubuntu-24\.04\.[0-9]+-live-server-amd64\.iso$ ]] || die "Unexpected ISO URL."
[ "$manifest" = https://releases.ubuntu.com/24.04/SHA256SUMS ] || die "Unexpected manifest URL."
[[ "$digest" =~ ^[0-9a-f]{64}$ ]] || die "Missing pinned SHA-256."
[ "$fingerprint" = 843938DF228D22F7B3742BC0D94AA3F0EFE21092 ] || die "Unexpected signing fingerprint."
curl -fsSL --retry 3 --max-time 60 "$manifest" -o "$work/SHA256SUMS"
curl -fsSL --retry 3 --max-time 60 "$manifest.gpg" -o "$work/SHA256SUMS.gpg"
curl -fsSL --retry 3 --max-time 60 "https://keyserver.ubuntu.com/pks/lookup?op=get&search=0x$fingerprint" -o "$work/key.asc"
mkdir -m 700 "$work/gnupg"
gpg --batch --homedir "$work/gnupg" --import "$work/key.asc"
gpg --batch --homedir "$work/gnupg" --export "$fingerprint" > "$work/key.gpg"
test -s "$work/key.gpg"
gpgv --status-fd 1 --keyring "$work/key.gpg" "$work/SHA256SUMS.gpg" "$work/SHA256SUMS" > "$work/signature.status"
grep -Fq "[GNUPG:] VALIDSIG $fingerprint " "$work/signature.status" || die "Wrong signer."
python3 - "$work/SHA256SUMS" "${url##*/}" "$digest" <<'PY'
import pathlib,sys
rows=[r.split(maxsplit=1) for r in pathlib.Path(sys.argv[1]).read_text().splitlines()]
matches=[r[0] for r in rows if len(r)==2 and r[1].lstrip("* ")==sys.argv[2]]
if matches != [sys.argv[3]]:
    raise SystemExit("Unique signed ISO digest does not match release pin")
PY
echo "Original vendor ISO manifest signature and pinned digest verified."
curl -fsSL --retry 3 --max-time 900 "$url" -o "$work/vendor.iso"
printf '%s  %s\n' "$digest" "$work/vendor.iso" | sha256sum --check --strict
mkdir "$work/payload" "$work/packages"
tools/build-desktop-deb.sh "$rev" "$work/packages"
deb=("$work/packages"/*.deb)
[ "${#deb[@]}" = 1 ] && test -f "${deb[0]}"
cp "${deb[0]}" "$work/payload/bip-home-setup.deb"
for file in identity.py claim_service.py profile.json usb-profile.json first_boot.py bip-box-first-boot.service; do
    git show "$rev:box/os/$file" > "$work/payload/$file"
done
git show "$rev:docs/bip-os-usb.md" > "$work/payload/README.md"
git show "$rev:docs/bip-box-claim.md" > "$work/payload/ownership.md"
git show "$rev:docs/bip-box-first-boot.md" > "$work/payload/first-boot.md"
python3 - "$work/payload/build.json" "$rev" "$digest" <<'PY'
import json,sys
json.dump(dict(stage="UNSIGNED-DEVELOPMENT-USB",source_commit=sys.argv[2],vendor_sha256=sys.argv[3],
               unattended_install=False,payload_installed=False,personalized=False),open(sys.argv[1],"w"),indent=2)
PY
(cd "$work/payload"; sha256sum bip-home-setup.deb identity.py claim_service.py profile.json usb-profile.json first_boot.py bip-box-first-boot.service README.md ownership.md first-boot.md build.json > SHA256SUMS)
# Extract only the small files we change; preserve signed kernel, initrd and
# hybrid boot structures. Do not unpack the 4 GB vendor ISO into a filesystem.
xorriso -osirrox on -indev "$work/vendor.iso" -extract /boot/grub/grub.cfg "$work/vendor-grub.cfg" -extract /md5sum.txt "$work/vendor-md5sum.txt"
python3 box/os/usb-config.py "$work/vendor-grub.cfg" "$work/vendor-md5sum.txt" "$work/payload" "$rev" "$work/grub.cfg" "$work/md5sum.txt"
iso="$out/BipOS-amd64-USB-DEV.iso"
xorriso -indev "$work/vendor.iso" -outdev "$iso" -overwrite on \
    -map "$work/grub.cfg" /boot/grub/grub.cfg \
    -map "$work/md5sum.txt" /md5sum.txt \
    -map "$work/payload" /bip \
    -boot_image any replay -commit
test -f "$iso" && test ! -L "$iso"
xorriso -indev "$iso" -report_el_torito plain -report_system_area plain > "$out/boot-layout.txt" 2>&1
grep -q 'BIOS' "$out/boot-layout.txt"
grep -q 'UEFI' "$out/boot-layout.txt"
grep -Eq 'GPT|MBR' "$out/boot-layout.txt"
mkdir "$work/verify"
xorriso -osirrox on -indev "$iso" -extract /bip "$work/verify/bip" -extract /boot/grub/grub.cfg "$work/verify/grub.cfg"
cmp "$work/grub.cfg" "$work/verify/grub.cfg"
(cd "$work/verify/bip"; sha256sum --check --strict SHA256SUMS)
cp "$work/payload/build.json" "$out/build.json"
cp "$work/signature.status" "$out/base-signature.status"
cp "$work/SHA256SUMS" "$out/vendor-SHA256SUMS"
cp "$work/SHA256SUMS.gpg" "$out/vendor-SHA256SUMS.gpg"
cp "$work/payload/README.md" "$out/README.md"
(cd "$out"; sha256sum BipOS-amd64-USB-DEV.iso build.json base-signature.status vendor-SHA256SUMS vendor-SHA256SUMS.gpg boot-layout.txt README.md > SHA256SUMS)
echo "Hybrid USB ISO built; actual USB boot test remains required."
