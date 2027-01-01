#!/usr/bin/env bash
# bip-home installer: your own BipPlay and/or BipPic home server, in one command.
#
#   curl -fsSL https://raw.githubusercontent.com/bip-apps/bip-home/main/install.sh | bash
#
# Prefer to read it first?
#   curl -fsSL -o install.sh https://raw.githubusercontent.com/bip-apps/bip-home/main/install.sh
#   less install.sh && bash install.sh
#
# Then you finish in your browser (a link and a QR code are printed), or in the terminal:
#   bash install.sh --web    finish in the browser (the default when there's no terminal to answer)
#   bash install.sh --local-web  finish in a browser on this PC, or through an existing SSH tunnel
#   bash install.sh --phone-code  show local SSH identity QR (read-only; no installation)
#   sudo bash install.sh --phone-prepare  fresh, local-only phone wizard (verified local bundle)
#   sudo bash install.sh --phone-resume  renew code for an incomplete phone-authorized setup
#   bash install.sh --cli    answer the four questions here instead
#   bash install.sh --web --unattended   no questions here at all; starts the page without printing a link
#                            (sign in later with: sudo bip web)
#   bash install.sh --box    a "Bip box" (docs/box.md): --web --unattended, then `bip box enable`
# Unattended (tests, scripts): bash install.sh --yes with BIP_EMAIL, BIP_TZ, BIP_APPS
# (bipplay|bippic|both), BIP_ACCESS (home|tailscale|domain), and optional BIP_* settings (README).
#   bash install.sh --check  read-only compatibility report (before sudo)
#   --add-docker-group        optional root-equivalent Docker membership for the installing user
# MIT License - https://github.com/bip-apps/bip-home
set -Eeuo pipefail

BIP_REPO="${BIP_REPO:-https://github.com/bip-apps/bip-home.git}"
BIP_INSTALL_URL="${BIP_INSTALL_URL:-https://raw.githubusercontent.com/bip-apps/bip-home/main/install.sh}"
export BIP_HOME="${BIP_HOME:-/opt/bip-home}"

say()  { printf '%s\n' "$*"; }
warn() { printf '  [!] %s\n' "$*" >&2; }
die()  { printf '\nError: %s\n' "$*" >&2; exit 1; }

FINISH=""   # web | cli
UNATTENDED=0 BOX=0 CHECK_ONLY=0 DOCKER_GROUP=0 LOCAL_WEB=0 PHONE_CODE=0 PHONE_PREPARE=0 PHONE_RESUME=0 DESKTOP_PREPARE=0
for a in "$@"; do
  case "$a" in
    --yes|-y) export BIP_YES=1 ;;
    --web) FINISH=web ;;
    --local-web) FINISH=web; LOCAL_WEB=1 ;;
    --phone-code) PHONE_CODE=1 ;;
    --phone-prepare) PHONE_PREPARE=1 ;;
    --phone-resume) PHONE_RESUME=1 ;;
    --desktop-prepare) DESKTOP_PREPARE=1 ;;
    --cli) FINISH=cli ;;
    --unattended) UNATTENDED=1; FINISH=web ;;
    --box) BOX=1; UNATTENDED=1; FINISH=web ;;
    --check) CHECK_ONLY=1 ;;
    --add-docker-group) DOCKER_GROUP=1 ;;
    --help|-h) sed -n '2,19p' "${BASH_SOURCE[0]:-/dev/null}" 2>/dev/null || true; exit 0 ;;
  esac
done

if [ "$LOCAL_WEB" = 1 ] && { [ "$BOX" = 1 ] || [ "$UNATTENDED" = 1 ] || [ "$FINISH" = cli ]; }; then
  die "Use --local-web separately from --box, --unattended and --cli."
fi

# --- 1. The machine -------------------------------------------------------------------------
[ "$(uname -s)" = Linux ] || die "bip-home runs on Linux (an old PC, a mini-PC or a Raspberry Pi 5 with Ubuntu or Debian)."
case "$(uname -m)" in
  x86_64|amd64|aarch64|arm64) ;;
  *) die "This computer is $(uname -m): bip-home needs a 64-bit system (x86_64 or arm64)." ;;
esac

OS_ID=""; OS_LIKE=""; OS_NAME="this Linux"
if [ -r /etc/os-release ]; then
  # shellcheck source=/dev/null
  . /etc/os-release; OS_ID="${ID:-}"; OS_LIKE="${ID_LIKE:-}"; OS_NAME="${PRETTY_NAME:-$OS_ID}"
fi
APT=0
case "$OS_ID $OS_LIKE" in
  *ubuntu*|*debian*) APT=1 ;;
  *) warn "$OS_NAME is not Ubuntu or Debian: bip-home is tested on those. It may work if Docker, git,"
     warn "curl, openssl and python3 are already installed; otherwise install them yourself first." ;;
esac

# Phone provisioning: print a public SSH identity from the console the owner
# already trusts. No passwords, no sudo, no host key changes, no network probes.
if [ "$PHONE_CODE" = 1 ] || [ "$PHONE_PREPARE" = 1 ] || [ "$PHONE_RESUME" = 1 ]; then
  command -v python3 >/dev/null || die "Python 3 is needed to prepare a phone code."
  command -v ssh-keygen >/dev/null || die "SSH is not available. Enable SSH on this computer first."
  command -v ip >/dev/null || die "No network address tool; use your computer's network settings."
  key=/etc/ssh/ssh_host_ecdsa_key.pub
  [ -r "$key" ] || die "No readable ECDSA SSH server public key. Enable SSH with your system's administrator first."
  fp="$(ssh-keygen -lf "$key" -E sha256 | awk '$1==256 && $NF=="(ECDSA)" {print $2}')"
  [ -n "$fp" ] || die "A standard 256-bit ECDSA SSH host key is required for this phone pilot."
  code="$(python3 - "${BIP_PHONE_HOST:-}" "${BIP_PHONE_PORT:-22}" "$fp" <<'PYPHONE'
import ipaddress, json, re, subprocess, sys
host, port, fingerprint = sys.argv[1:]
def allowed(a):
    return any(a in ipaddress.ip_network(n) for n in
               ("10.0.0.0/8", "172.16.0.0/12", "192.168.0.0/16", "100.64.0.0/10"))
try:
    addresses = [a["local"] for i in json.loads(subprocess.check_output(["ip","-j","-4","addr","show"], text=True))
                 for a in i.get("addr_info", []) if a.get("family") == "inet" and allowed(ipaddress.IPv4Address(a["local"]))]
    if not host:
        try:
            route = json.loads(subprocess.check_output(["ip","-j","-4","route","get","1.1.1.1"], text=True,
                                                       stderr=subprocess.DEVNULL))[0]
            preferred = route.get("prefsrc", "")
        except Exception:
            preferred = ""
        host = preferred if preferred in addresses else (addresses[0] if len(addresses) == 1 else "")
    if host not in addresses or not allowed(ipaddress.IPv4Address(host)):
        sys.exit("Choose this computer's local Wi-Fi or Tailscale address with BIP_PHONE_HOST. No public address allowed.")
    if not port.isascii() or not port.isdecimal() or not 1 <= int(port) <= 65535:
        sys.exit("Choose the actual SSH port (1–65535).")
    if not re.fullmatch(r"SHA256:[A-Za-z0-9+/]{43}", fingerprint):
        sys.exit("Unexpected SSH key fingerprint.")
    print(f"biphome-ssh:v1:{host}:{int(port)}:{fingerprint}")
except (ValueError, OSError, subprocess.SubprocessError, KeyError, IndexError):
    sys.exit("Could not determine the local SSH public identity.")
PYPHONE
)" || die "Phone setup code was not created."
  if [ "$PHONE_RESUME" = 1 ]; then
    [ "$#" = 1 ] && [ "$(id -u)" = 0 ] || die "Use sudo bash install.sh --phone-resume by itself."
    [ "$BIP_HOME" = /opt/bip-home ] && [ -f /opt/bip-home/.phone-prepared ] && [ ! -e /opt/bip-home/.setup-done ] || die "No incomplete phone-authorized setup at the standard path."
    [ -x /opt/bip-home/app/bin/bip ] || die "Installed wizard is missing."
    exec env -i PATH=/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin HOME=/root LANG=C.UTF-8 BIP_HOME=/opt/bip-home BIP_PHONE_IDENTITY="$code" /opt/bip-home/app/bin/bip web --first-run --local-only --phone-setup
  elif [ "$PHONE_PREPARE" = 1 ]; then
    [ "$#" = 1 ] || die "Use --phone-prepare by itself."
    [ "$(id -u)" = 0 ] || die "Open a trusted console and run sudo bash install.sh --phone-prepare."
    here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
    [ -f "$here/lib/phone-prepare.sh" ] && [ -f "$here/bin/bip" ] && [ -d "$here/web/app" ] || die "Use a verified, complete local release bundle."
    # The root-authorized pilot must not carry overrides into initial system changes.
    [ "$BIP_HOME" = /opt/bip-home ] || die "Phone setup uses the standard installation path."
    for name in ${!BIP_@}; do
      case "$name" in BIP_HOME|BIP_REPO|BIP_INSTALL_URL|BIP_PHONE_HOST|BIP_PHONE_PORT) ;;
        *) die "Remove custom BIP settings before phone preparation: $name." ;;
      esac
    done
    . "$here/lib/phone-prepare.sh"
    phone_prepare_guard /opt/bip-home /usr/local/bin/bip /etc/systemd/system/bip-home-web.service
    # Root approval occurs here, on the trusted console, not over the phone.
    say "Preparing a fresh Bip Home admin wizard, local-only; no router or SSH settings changed."
    export BIP_NO_PACKAGES=1 BIP_PHONE_IDENTITY="$code"
    FINISH=web; LOCAL_WEB=1
  else
  say "Bip Home: connect your phone to this computer (read-only pilot)"
  say "Use the QR code inside BipPlay or BipPic > Set up a new Bip Home."
  say "Scan only from a computer you own and trust. This is a public identity, not a password."
  if command -v qrencode >/dev/null; then printf '%s' "$code" | qrencode -t ANSIUTF8 -m 2 || true; fi
  say "$code"
  say "SSH must already be enabled and accessible. Enter your existing non-root account on the phone only after verifying this identity."
  exit 0
  fi
fi

# Desktop installer: root authorization is provided by a fixed, packaged Polkit helper.
# No SSH server, password authentication or new public listener is necessary.
if [ "$DESKTOP_PREPARE" = 1 ]; then
  [ "$#" = 1 ] && [ "$(id -u)" = 0 ] || die "Open the Bip Home graphical installer and approve preparation."
  here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
  [ "$BIP_HOME" = /opt/bip-home ] && [ -f "$here/lib/phone-prepare.sh" ] && [ -f "$here/bin/bip" ] && [ -d "$here/web/app" ] || die "Use the verified local package."
  for name in ${!BIP_@}; do
    case "$name" in BIP_HOME|BIP_REPO|BIP_INSTALL_URL) ;;
      *) die "Remove custom Bip settings before desktop preparation: $name." ;;
    esac
  done
  . "$here/lib/phone-prepare.sh"
  phone_prepare_guard /opt/bip-home /usr/local/bin/bip /etc/systemd/system/bip-home-web.service
  export BIP_NO_PACKAGES=1
  FINISH=web; LOCAL_WEB=1
fi

# Read-only compatibility check: no sudo, packages, directories or service changes.
if [ "$CHECK_ONLY" = 1 ]; then
  command -v python3 >/dev/null || die "Python 3 is needed for the compatibility check."
  say "Bip Home compatibility check (no changes)"
  python3 - "$BIP_HOME" "${BIP_APPS:-both}" <<'PYCHECK'
import pathlib, shutil, socket, sys
root = pathlib.Path(sys.argv[1]).expanduser().absolute()
apps = sys.argv[2]
if apps not in ("bipplay", "bippic", "both"):
    sys.exit("Choose BIP_APPS=bipplay, bippic, or both.")
parent = root
while not parent.exists() and parent != parent.parent:
    parent = parent.parent
if not parent.is_dir():
    sys.exit("Installation path is not a directory. Choose another location.")
disk = shutil.disk_usage(parent).free / 1024**3
with open("/proc/meminfo") as f:
    mem = int(next(x.split()[1] for x in f if x.startswith("MemTotal:"))) / 1024**2
mem_target = 4 if apps == "bipplay" else 8
print(f"Memory: {mem:.1f} GiB (recommended {mem_target} GiB for {apps})")
print(f"Free storage: {disk:.1f} GiB at {parent} (50 GiB recommended, plus originals)")
issues = []
if mem < 2: issues.append("Less than 2 GiB RAM: unsupported.")
elif mem < mem_target - 0.25: print("ATTENTION: consider more memory for the selected apps.")
if disk < 10: issues.append("Less than 10 GiB free: select a larger drive.")
elif disk < 50: print("ATTENTION: less than recommended space. Choose media storage before installing.")
if (root / ".setup-done").exists() or (root / "bip.conf").exists():
    print("EXISTING BIP HOME: use backup/update, not a fresh setup.")
else:
    print("No Bip Home configuration at the proposed path.")
for port in (8090, 7443, 7444, 8787, 8791, 2283):
    with socket.socket(socket.AF_INET, socket.SOCK_STREAM) as s:
        try:
            s.bind(("0.0.0.0", port))
        except OSError:
            print(f"ATTENTION: TCP {port} is in use or unavailable; existing services are not changed.")
print("Docker:", "installed" if shutil.which("docker") else "not installed (setup may install it)")
print("Network: home Wi-Fi first; domain not required.")
for issue in issues: print("BLOCKED:", issue)
if issues: sys.exit(1)
print("Preflight complete. Resolve attention items before continuing. No files or services changed.")
PYCHECK
  exit $?
fi

# --- 2. Administrator rights ------------------------------------------------------------------
if [ "$(id -u)" != 0 ] && [ "${BIP_ALLOW_USER:-0}" != 1 ]; then
  command -v sudo >/dev/null 2>&1 || die "Please run this as root (sudo isn't installed)."
  say "bip-home needs administrator rights (to install Docker and its services). sudo may ask your password."
  self="${BASH_SOURCE[0]:-}"
  if [ -z "$self" ] || [ ! -f "$self" ]; then        # piped from curl: fetch ourselves to a file
    self="$(mktemp /tmp/bip-install.XXXXXX.sh)"
    curl -fsSL "$BIP_INSTALL_URL" -o "$self" || die "Couldn't download the installer again."
  fi
  if [ "$UNATTENDED" = 0 ] && [ -r /dev/tty ]; then exec sudo -E bash "$self" "$@" </dev/tty; else exec sudo -E bash "$self" "$@"; fi
fi

# --- 3. Resources ---------------------------------------------------------------------------
mem=$(awk '/MemTotal/ {printf "%d", ($2/1024/1024)+0.5}' /proc/meminfo)
if [ "$PHONE_PREPARE" = 1 ] || [ "$DESKTOP_PREPARE" = 1 ]; then
  mkdir -m 755 "$BIP_HOME" || die "Installation path appeared during preparation. Stop and inspect it."
else
  mkdir -p "$BIP_HOME"
fi
disk=$(df -Pk "$BIP_HOME" | awk 'NR==2 {printf "%d", $4/1024/1024}')
[ "$mem" -ge 2 ] || die "This computer has ${mem} GB of memory; at least 2 GB is required to start (4 GB for BipPlay, 8 GB for BipPic or both recommended)."
[ "$disk" -ge "${BIP_MIN_DISK_GB:-10}" ] || die "Only ${disk} GB of free disk space in $BIP_HOME; at least ${BIP_MIN_DISK_GB:-10} GB is needed to start (50 GB recommended, plus media storage)."
say "Computer: $OS_NAME, $(uname -m), ${mem} GB memory, ${disk} GB free in $BIP_HOME."

# --- 4. Tools: git, curl, openssl, python3, qrencode; Docker -----------------------------------
missing=""
for t in git curl openssl python3; do command -v "$t" >/dev/null 2>&1 || missing="$missing $t"; done
command -v qrencode >/dev/null 2>&1 || missing="$missing qrencode"
if [ -n "$missing" ]; then
  if [ "$APT" = 1 ] && [ "${BIP_NO_PACKAGES:-0}" != 1 ]; then
    say "Installing:$missing"
    export DEBIAN_FRONTEND=noninteractive
    # shellcheck disable=SC2086  # word splitting of the package list is wanted
    apt-get -o DPkg::Lock::Timeout=600 update -qq && apt-get -o DPkg::Lock::Timeout=600 install -y -qq $missing ca-certificates >/dev/null || die "apt-get install failed."
  else
    for t in $missing; do [ "$t" = qrencode ] || die "Please install: $t"; done
  fi
fi

if ! command -v docker >/dev/null 2>&1; then
  [ "${BIP_NO_PACKAGES:-0}" = 1 ] && die "Docker is missing."
  say "Installing Docker (official script from get.docker.com)..."
  curl -fsSL https://get.docker.com | sh || die "Docker didn't install. See https://docs.docker.com/engine/install/"
fi
docker info >/dev/null 2>&1 || { systemctl enable --now docker >/dev/null 2>&1 || true; }
docker info >/dev/null 2>&1 || die "Docker is installed but not running (try: sudo systemctl start docker)."
cv="$(docker compose version --short 2>/dev/null || echo 0)"
case "$cv" in
  v*) cv="${cv#v}" ;;
esac
cmaj="${cv%%.*}"; cmin="${cv#*.}"; cmin="${cmin%%.*}"
if [ "${cmaj:-0}" -lt 2 ] || { [ "$cmaj" = 2 ] && [ "${cmin:-0}" -lt 20 ]; }; then
  die "Docker Compose $cv is too old (2.20+ needed). Update Docker: curl -fsSL https://get.docker.com | sh"
fi
# Docker group membership is root-equivalent; never grant implicitly.
if [ "$DOCKER_GROUP" = 1 ] && [ -n "${SUDO_USER:-}" ] && [ "$SUDO_USER" != root ] && getent group docker >/dev/null; then
  warn "Explicitly granting Docker group membership to $SUDO_USER (root-equivalent access)."
  id -nG "$SUDO_USER" | grep -qw docker || usermod -aG docker "$SUDO_USER" || true
fi

# --- 5. bip-home itself -----------------------------------------------------------------------
here="$(cd "$(dirname "${BASH_SOURCE[0]:-.}")" 2>/dev/null && pwd || echo "")"
if [ -n "$here" ] && [ -f "$here/bin/bip" ] && [ -d "$here/lib" ]; then
  src="$here"                                  # run from a downloaded copy of the repository
else
  src="$BIP_HOME/src/bip-home"
  if [ -d "$src/.git" ]; then git -C "$src" pull -q --ff-only || true
  else mkdir -p "$BIP_HOME/src"; git clone -q --depth 1 "$BIP_REPO" "$src" || die "Couldn't download bip-home from $BIP_REPO"; fi
fi
BIN_DIR="${BIP_BIN_DIR:-/usr/local/bin}"
mkdir -p "$BIP_HOME/app" "$BIN_DIR"
rm -rf "$BIP_HOME/app.new"; mkdir -p "$BIP_HOME/app.new"
cp -R "$src/bin" "$src/lib" "$BIP_HOME/app.new/"
[ -d "$src/web" ] && cp -R "$src/web" "$BIP_HOME/app.new/"
[ -f "$src/VERSION" ] && cp "$src/VERSION" "$BIP_HOME/app.new/"
chmod 755 "$BIP_HOME/app.new/bin/bip"
rm -rf "$BIP_HOME/app"; mv "$BIP_HOME/app.new" "$BIP_HOME/app"
ln -sf "$BIP_HOME/app/bin/bip" "$BIN_DIR/bip"
chmod 755 "$BIP_HOME"

# --- 6. The questions and the rest: in the browser (`bip web`) or here (`bip setup`) ----------------
if [ -z "$FINISH" ]; then
  if [ "${BIP_YES:-0}" = 1 ]; then FINISH=cli
  elif [ -f "$BIP_HOME/.setup-done" ]; then FINISH=cli          # already installed: re-run the terminal setup
  elif [ -r /dev/tty ] && { : </dev/tty; } 2>/dev/null; then
    say ""
    say "Where do you want to answer the four questions?"
    say "  1) In a browser, on your phone or computer (easiest: a QR code to scan)"
    say "  2) Here, in this terminal"
    printf 'Choose 1 or 2 [1]: ' >/dev/tty
    IFS= read -r a </dev/tty || a=""
    case "$a" in 2) FINISH=cli ;; *) FINISH=web ;; esac
  else
    FINISH=web
  fi
fi
args=()
for a in "$@"; do case "$a" in --web|--local-web|--cli|--unattended|--box|--add-docker-group) ;; *) args+=("$a") ;; esac; done
if [ "$BOX" = 1 ]; then
  exec "$BIP_HOME/app/bin/bip" box enable        # the page + the setup code from bip-box.txt (docs/box.md)
fi
if [ "$PHONE_PREPARE" = 1 ]; then
  (umask 077; touch "$BIP_HOME/.phone-prepared")
  exec "$BIP_HOME/app/bin/bip" web --first-run --local-only --phone-setup
fi
if [ "$DESKTOP_PREPARE" = 1 ]; then
  (umask 077; touch "$BIP_HOME/.phone-prepared")
  exec "$BIP_HOME/app/bin/bip" web --first-run --local-only --desktop-setup
fi
if [ "$LOCAL_WEB" = 1 ]; then
  exec "$BIP_HOME/app/bin/bip" web --first-run --local-only
fi
if [ "$FINISH" = web ] && [ "$UNATTENDED" = 1 ]; then
  exec "$BIP_HOME/app/bin/bip" web --first-run --no-link
fi
if [ "$FINISH" = web ]; then
  exec "$BIP_HOME/app/bin/bip" web --first-run
fi
exec "$BIP_HOME/app/bin/bip" setup "${args[@]}"
