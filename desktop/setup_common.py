"""Shared read-only checks, fixed action plans and result parsing."""
import pathlib
import platform
import re
import shutil
import subprocess
from lan_pairing import select_lan

BASE = pathlib.Path("/opt/bip-home")
HELPER = "/usr/lib/bip-home-setup/prepare"
ACTIONS = frozenset(("dependencies", "desktop", "phone", "resume-desktop", "resume-phone"))
URL = re.compile(r"BIP_DESKTOP_URL=(http://127\.0\.0\.1:8090/setup\?token=[0-9a-f]{48})")
PHONE = re.compile(r"biphome-web:v1:([0-9.]{7,15}):([0-9]{1,5}):SHA256:([A-Za-z0-9+/]{43}):([0-9a-f]{48})")
ANSI = re.compile(r"\x1b\[[0-?]*[ -/]*[@-~]")


def classify(base=BASE):
    if (base / ".setup-done").exists():
        return "complete"
    if (base / ".phone-prepared").is_file():
        return "resume"
    if base.exists() or base.is_symlink():
        return "existing"
    return "fresh"


def facts(base=BASE):
    with open("/proc/meminfo") as f:
        memory = int(next(x.split()[1] for x in f if x.startswith("MemTotal:"))) / 1024**2
    disk = shutil.disk_usage("/opt").free / 1024**3
    docker = shutil.which("docker") is not None
    ssh = pathlib.Path("/etc/ssh/ssh_host_ecdsa_key.pub").is_file() and shutil.which("ssh-keygen") is not None
    linux = platform.system() == "Linux" and platform.machine() in ("x86_64", "aarch64", "arm64")
    try:
        select_lan()
        lan = True
    except (OSError, ValueError, subprocess.SubprocessError):
        lan = False
    return {"lan": lan, "state": classify(base), "memory": memory, "disk": disk,
            "docker": docker, "ssh": ssh, "compatible": linux and memory >= 4 and disk >= 40}


def action_plan(f, mode):
    # Existing installation cannot be overwritten, even on healthy hardware.
    if mode == "lan":
        if not f.get("lan"):
            return None
        mode = "desktop"  # Fixed administrator helper, loopback only.
    if mode not in ("desktop", "phone"):
        return None
    if f["state"] == "resume":
        return "resume-" + mode if mode == "desktop" or f["ssh"] else None
    if f["state"] != "fresh" or not f["compatible"]:
        return None
    if not f["docker"]:
        return "dependencies"
    if mode == "phone" and not f["ssh"]:
        return None
    return mode


def parse_output(line):
    """Return only protocol-shaped outputs, never display raw privileged logs."""
    line = ANSI.sub("", line).strip()
    match = URL.fullmatch(line)
    if match:
        return ("url", match.group(1))
    if PHONE.fullmatch(line):
        return ("phone", line)
    if line == "BIP_DEPS_READY":
        return ("deps", "")
    if line.startswith("Error:"):
        # Prevent secret-bearing URLs/QR data from being displayed in generic error text.
        if "token=" not in line and "biphome-web:" not in line:
            return ("error", line[:400])
    return (None, None)


