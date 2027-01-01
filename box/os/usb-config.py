"""Generate an interactive-only Bip OS USB menu and updated media manifest."""
import argparse
import hashlib
import re
from pathlib import Path


def menu(original, rev):
    if not re.fullmatch(r"[0-9a-f]{40}", rev):
        raise ValueError("Expected exact source commit")
    if "/casper/vmlinuz" not in original or "/casper/initrd" not in original:
        raise ValueError("Unexpected vendor boot configuration")
    # The normal entry keeps the graphical/text local console expected by
    # Ubuntu. The second entry is an explicit serial diagnostic for CI.
    # No autoinstall, seed file, storage target, default account or password.
    head = f"""# Bip OS unsigned development USB installer
if serial --unit=0 --speed=115200; then
  terminal_output console serial
  terminal_input console serial
fi
echo "BIP_OS_USB_MENU {rev}"
menuentry 'Bip OS - install Ubuntu Server (manual disk selection)' {{
    set gfxpayload=keep
    linux /casper/vmlinuz ---
    initrd /casper/initrd
}}
menuentry 'Bip OS - serial diagnostic (interactive installer)' {{
    set gfxpayload=keep
    linux /casper/vmlinuz console=tty0 console=ttyS0,115200n8 ---
    initrd /casper/initrd
}}
"""
    # Preserve Ubuntu's original kernel options and fallback entries while
    # requiring an explicit menu selection in the remastered image.
    # Fail closed if the verified vendor ISO changes its installer policy.
    if re.search(r"(?im)^\s*(linux|linuxefi)\s+.*\bautoinstall\b", original):
        raise ValueError("Unexpected unattended installer entry")
    return head + "\n# Original vendor fallback entries\n" + original + "\nset default=0\nset timeout=-1\n"


def media_manifest(original, grub, payload):
    target = "boot/grub/grub.cfg"
    lines = original.splitlines()
    result = []
    replaced = 0
    for line in lines:
        m = re.fullmatch(r"([0-9a-fA-F]{32}) [ *](.+)", line)
        if not m:
            raise ValueError("Unexpected media checksum format")
        path = m.group(2).removeprefix("./")
        if path == target:
            result.append(f"{hashlib.md5(grub).hexdigest()}  {m.group(2)}")
            replaced += 1
        else:
            result.append(line)
    if replaced != 1:
        raise ValueError("Expected exactly one vendor GRUB checksum entry")
    for p in sorted(payload.iterdir()):
        if not p.is_file() or p.is_symlink():
            raise ValueError("Expected a flat, regular-file payload")
        result.append(f"{hashlib.md5(p.read_bytes()).hexdigest()}  ./bip/{p.name}")
    return "\n".join(result) + "\n"


def main():
    p = argparse.ArgumentParser(description=__doc__)
    p.add_argument("original_grub", type=Path)
    p.add_argument("original_manifest", type=Path)
    p.add_argument("payload", type=Path)
    p.add_argument("revision")
    p.add_argument("new_grub", type=Path)
    p.add_argument("new_manifest", type=Path)
    args = p.parse_args()
    grub = menu(args.original_grub.read_text(), args.revision).encode()
    args.new_grub.write_bytes(grub)
    args.new_manifest.write_text(media_manifest(args.original_manifest.read_text(), grub, args.payload))


if __name__ == "__main__":
    main()
