#!/usr/bin/env bash
# Boot an actual read-only USB device in a disposable VM with no writable
# installation target drive, network, or host device passthrough.
set -Eeuo pipefail
cd "$(dirname "$0")/.."
die() { echo "Bip OS USB boot: $*" >&2; exit 1; }
[ "${GITHUB_ACTIONS:-}" = true ] && [ "${RUNNER_OS:-}" = Linux ] || die "Use disposable CI."
[ "$#" -eq 1 ] || die "Specify output directory."
out="$1"; iso="$out/BipOS-amd64-USB-DEV.iso"
test -f "$iso" && test ! -L "$iso"
(cd "$out"; sha256sum --check --strict SHA256SUMS)
rev="$(git rev-parse --verify HEAD^{commit})"
test "$(python3 -c 'import json,sys;print(json.load(open(sys.argv[1]))["source_commit"])' "$out/build.json")" = "$rev"
work="$(mktemp -d)"; pid=""
trap 'if [ -n "$pid" ]; then kill "$pid" 2>/dev/null || true; wait "$pid" 2>/dev/null || true; fi; rm -rf "$work"' EXIT
accel=(-accel tcg -cpu max)
if [ -r /dev/kvm ] && [ -w /dev/kvm ]; then accel=(-accel kvm -cpu host); fi
common=(-machine q35 "${accel[@]}" -m 4096 -smp 2 -display none -nic none -no-reboot
    -drive "if=none,id=stick,format=raw,file=$iso,readonly=on"
    -device qemu-xhci,id=usb -device usb-storage,bus=usb.0,drive=stick,bootindex=1,removable=on)
code=/usr/share/OVMF/OVMF_CODE_4M.fd
vars=/usr/share/OVMF/OVMF_VARS_4M.fd
test -f "$code" && test -f "$vars"
cp "$vars" "$work/vars.fd"
# Verify BIOS hybrid USB boot menu first. No disk and no automatic boot.
for mode in bios uefi; do
    firmware=()
    if [ "$mode" = uefi ]; then
        firmware=(-drive "if=pflash,format=raw,readonly=on,file=$code" -drive "if=pflash,format=raw,file=$work/vars.fd")
    fi
    serial="$out/$mode-serial.log"
    : > "$serial"
    qemu-system-x86_64 "${common[@]}" "${firmware[@]}" -monitor unix:"$work/$mode.sock",server=on,wait=off \
      -serial file:"$serial" > "$out/$mode-qemu.log" 2>&1 &
    pid=$!
    seen=0
    for _ in $(seq 1 60); do
        if grep -Fq "BIP_OS_USB_MENU $rev" "$serial"; then seen=1; break; fi
        kill -0 "$pid" 2>/dev/null || break
        sleep 2
    done
    if [ "$seen" -ne 1 ]; then tail -100 "$serial"; cat "$out/$mode-qemu.log"; die "$mode USB menu not verified."; fi
    echo "BIP_OS_USB_MENU_VERIFIED $mode $rev"
    if [ "$mode" = uefi ]; then
        # The default entry is manual and waits forever. Choose the test-only
        # interactive serial diagnostic entry; no real target disk is present.
        sleep 2
        python3 - "$work/$mode.sock" <<'PY'
import socket,sys,time
with socket.socket(socket.AF_UNIX) as m:
    m.settimeout(3)
    m.connect(sys.argv[1])
    m.recv(4096)
    m.sendall(b"sendkey down\n")
    time.sleep(.5)
    m.sendall(b"sendkey ret\n")
    time.sleep(.5)
PY
        live=0
        for _ in $(seq 1 120); do
            # Confirm the live installer actually reached its userspace UI
            # (not merely GRUB). Strip terminal control codes for searching.
            if grep -aEi 'Welcome to Ubuntu|Choose your language|language selection|Subiquity.*(started|running)|subiquity/[a-z_-]+:.*(start|finish)' "$serial" >/dev/null; then
                live=1; break
            fi
            kill -0 "$pid" 2>/dev/null || break
            sleep 3
        done
        if [ "$live" -ne 1 ]; then tail -100 "$serial"; cat "$out/$mode-qemu.log"; die "UEFI live installer userspace not verified."; fi
        echo "BIP_OS_USB_LIVE_INSTALLER_VERIFIED $rev"
    fi
    kill "$pid" 2>/dev/null || true; wait "$pid" 2>/dev/null || true; pid=""
done
(cd "$out"; sha256sum --check --strict SHA256SUMS)
printf 'BIP_OS_USB_BOOT_VERIFIED %s\nBIOS menu: passed\nUEFI menu: passed\nUEFI live installer: passed\nNo target disk attached, no installation performed.\n' "$rev" | tee "$out/BOOT-VERIFIED.txt"
