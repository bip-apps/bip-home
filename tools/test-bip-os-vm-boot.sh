#!/usr/bin/env bash
# Boot a copy-on-write overlay in QEMU, no network and no physical disks.
set -Eeuo pipefail
cd "$(dirname "$0")/.."
die() { printf 'Bip OS VM boot: %s\n' "$*" >&2; exit 1; }
[ "${GITHUB_ACTIONS:-}" = true ] && [ "${RUNNER_OS:-}" = Linux ] || die "Use the disposable CI runner."
[ "$#" -eq 1 ] || die "Specify the output directory."
out="$1"
image="$out/BipOS-amd64-DEV-VM.qcow2"
test -f "$image" && test ! -L "$image" || die "Expected a regular image file."
(cd "$out"; sha256sum --check --strict SHA256SUMS)
rev="$(git rev-parse --verify HEAD^{commit})"
test "$(python3 -c 'import json,sys;print(json.load(open(sys.argv[1]))["source_commit"])' "$out/build.json")" = "$rev"
work="$(mktemp -d)"
pid=""
trap 'if [ -n "$pid" ]; then kill "$pid" 2>/dev/null || true; wait "$pid" 2>/dev/null || true; fi; rm -rf "$work"' EXIT
code=/usr/share/OVMF/OVMF_CODE_4M.fd
vars=/usr/share/OVMF/OVMF_VARS_4M.fd
test -f "$code" && test -f "$vars" || die "UEFI firmware missing."
cp "$vars" "$work/vars.fd"
# Snapshot mode isolates all guest disk writes. UEFI variable storage is a copy.
touch "$out/boot-serial.log"
accelerator=(-accel tcg -cpu max)
if [ -r /dev/kvm ] && [ -w /dev/kvm ]; then accelerator=(-accel kvm -cpu host); fi
qemu-system-x86_64 -machine q35 "${accelerator[@]}" -m 2048 -smp 2 \
  -drive if=pflash,format=raw,readonly=on,file="$code" \
  -drive if=pflash,format=raw,file="$work/vars.fd" \
  -drive if=virtio,format=qcow2,file="$image",snapshot=on \
  -display none -monitor none -serial file:"$out/boot-serial.log" -nic none -no-reboot \
  > "$out/qemu.log" 2>&1 &
pid=$!
for i in $(seq 1 100); do
    if grep -Fq "BIP_OS_BOOT_OK $rev" "$out/boot-serial.log"; then
        kill "$pid" 2>/dev/null || true; wait "$pid" 2>/dev/null || true; pid=""
        (cd "$out"; sha256sum --check --strict SHA256SUMS)
        printf 'BIP_OS_VM_BOOT_VERIFIED %s\n' "$rev" | tee "$out/BOOT-VERIFIED.txt"
        exit 0
    fi
    kill -0 "$pid" 2>/dev/null || break
    sleep 3
done
tail -100 "$out/boot-serial.log" || true
cat "$out/qemu.log" || true
die "No verified boot marker. Do not distribute this image."
