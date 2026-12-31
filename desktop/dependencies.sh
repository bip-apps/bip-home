# Trusted fixed dependency plan. The caller must be root, on a fresh host,
# with administrator approval. Never import keys, replace engine or remove packages.
desktop_compose_candidate() {
  local pkg ver
  for pkg in docker-compose-v2 docker-compose; do
    ver="$(apt-cache policy "$pkg" | awk '/Candidate:/ {print $2; exit}')"
    ver="${ver#*:}"
    if [[ "$ver" =~ ^([0-9]+)\.([0-9]+) ]] && ((10#${BASH_REMATCH[1]} > 2 || (10#${BASH_REMATCH[1]} == 2 && 10#${BASH_REMATCH[2]} >= 20))); then
      printf '%s\n' "$pkg"; return 0
    fi
  done
  return 1
}

desktop_simulation_safe() {
  # APT simulation emits "Remv ..." for removals and "Inst pkg [old-version] ..."
  # for changes to installed packages. Refuse both; only clean additions allowed.
  ! grep -Eq '^(Remv|Purg) |^Inst [^ ]+ \[' <<<"$1"
}

desktop_fresh_host() {
  local p
  for p in /opt/bip-home /usr/local/bin/bip /etc/systemd/system/bip-home-web.service /etc/cron.d/bip-home /etc/cron.d/bip-home-backup /usr/lib/systemd/system/bip-home-web.service; do
    [ ! -e "$p" ] && [ ! -L "$p" ] || die "An existing Bip Home integration was found; do not use fresh setup."
  done
  python3 - <<'PY'
import shutil, sys
with open('/proc/meminfo') as f:
    mem=int(next(x.split()[1] for x in f if x.startswith('MemTotal:')))
if mem < 4*1024*1024 or shutil.disk_usage('/opt').free < 40*1024**3:
    sys.exit('At least 4 GiB of RAM and 40 GiB free at /opt are required. Prepare storage first.')
PY
}

desktop_install_dependencies() {
  desktop_fresh_host
  . /etc/os-release
  case "${ID:-}" in ubuntu|debian) ;; *) die "Automatic dependencies are available only on Debian or Ubuntu." ;; esac
  systemctl is-system-running --quiet || die "This installer needs a healthy systemd host."
  if command -v docker >/dev/null || [ -e /var/run/docker.sock ] || [ -e /var/lib/docker ] || [ -e /var/lib/containerd ]; then
    die "An existing Docker/containerd installation or data exists. Bip will not change it."
  fi
  local pkg
  for pkg in docker.io docker-ce docker-ce-cli docker-desktop moby-engine containerd containerd.io podman-docker; do
    if dpkg-query -W -f='${db:Status-Abbrev}' "$pkg" 2>/dev/null | grep -q '^ii'; then
      die "An existing container engine package was found. Bip will not replace it."
    fi
  done
  export DEBIAN_FRONTEND=noninteractive LC_ALL=C
  echo "Refreshing the computer's existing signed APT repositories…"
  apt-get -o APT::Update::Error-Mode=any -o Acquire::Retries=2 update || die "Could not refresh package metadata."
  local compose plan engine
  engine="$(apt-cache policy docker.io | awk '/Candidate:/ {print $2; exit}')"
  engine="${engine#*:}"
  [[ "$engine" =~ ^([0-9]+)\. ]] && ((10#${BASH_REMATCH[1]} >= 28)) || die "Docker Engine 28+ is not available from your existing APT repositories."
  compose="$(desktop_compose_candidate)" || die "A compatible Compose (2.20+) is not available from your existing APT repositories."
  plan="$(apt-get -s --no-remove --no-upgrade install docker.io "$compose")" || die "No safe package plan is available."
  desktop_simulation_safe "$plan" || die "APT would remove or change existing packages; no packages were installed."
  echo "Installing distribution Docker Engine and Compose (no Docker-group membership change)…"
  apt-get -y --no-remove --no-upgrade -o DPkg::Lock::Timeout=60 install docker.io "$compose" || die "Package installation stopped. Review your system package manager before retrying."
  docker info >/dev/null 2>&1 || die "Docker was installed but is not running. No automatic restart was attempted."
  echo "BIP_DEPS_READY"
}
