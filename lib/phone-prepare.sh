# Fresh setup only. Sourced by the explicitly root-authorized phone bootstrap.
# Read-only before installing: never replace an existing app, system unit or Docker namespace.
phone_prepare_guard() {
  local path
  for path in "$@"; do
    [ ! -e "$path" ] && [ ! -L "$path" ] || die "Existing file or installation at $path. Use existing server management, not fresh phone setup."
  done
  for path in /etc/cron.d/bip-home /etc/cron.d/bip-home-backup /usr/lib/systemd/system/bip-home-web.service /lib/systemd/system/bip-home-web.service; do
    [ ! -e "$path" ] && [ ! -L "$path" ] || die "Existing Bip Home integration: $path."
  done
  local tool
  for tool in git curl openssl python3 docker ip systemctl; do
    command -v "$tool" >/dev/null 2>&1 || die "Install $tool on this computer first. Phone setup will not install system packages."
  done
  systemctl is-system-running --quiet || die "This pilot needs a healthy systemd host."
  [ -z "${DOCKER_HOST:-}" ] && [ -z "${DOCKER_CONTEXT:-}" ] && [ -z "${DOCKER_CONFIG:-}" ] || die "Clear Docker connection overrides before local setup."
  [ "$(docker context show)" = default ] && [ "$(docker context inspect default --format '{{.Endpoints.docker.Host}}')" = unix:///var/run/docker.sock ] || die "Select the local default Docker daemon."
  docker info >/dev/null 2>&1 || die "Docker must already be working. No Docker service changes will be made."
  local engine cv
  engine="$(docker version --format '{{.Server.Version}}')" || die "Cannot verify Docker Engine version."
  [[ "$engine" =~ ^([0-9]+)\. ]] && ((10#${BASH_REMATCH[1]} >= 28)) || die "Docker Engine 28+ is required for loopback-only admin setup."
  cv="$(docker compose version --short)" || die "Docker Compose 2.20+ is required."
  cv="${cv#v}"
  [[ "$cv" =~ ^([0-9]+)\.([0-9]+)\. ]] || die "Unknown Docker Compose version."
  (( 10#${BASH_REMATCH[1]} > 2 || (10#${BASH_REMATCH[1]} == 2 && 10#${BASH_REMATCH[2]} >= 20) )) || die "Docker Compose 2.20+ is required."
  local containers projects networks volumes
  containers="$(docker ps -a --format '{{.Names}}')" || die "Cannot inspect container names."
  projects="$(docker ps -a --format '{{.Label "com.docker.compose.project"}}')" || die "Cannot inspect Compose projects."
  networks="$(docker network ls --format '{{.Name}}')" || die "Cannot inspect networks."
  volumes="$(docker volume ls --format '{{.Name}}')" || die "Cannot inspect volumes."
  if grep -Eq '^(bip-|immich[_-])' <<<"$containers" || grep -Eq '^(bip-home|immich)$' <<<"$projects" || grep -Eq '^(bip-home|immich_default)$' <<<"$networks" || grep -Eq '^(bip-home[_-]|immich[_-])' <<<"$volumes"; then
    die "Existing Bip or Immich Docker resources. Fresh phone setup will not modify them."
  fi
  python3 - <<'PYPORT'
import shutil, socket, sys
with open('/proc/meminfo') as f:
    mem = int(next(x.split()[1] for x in f if x.startswith('MemTotal:')))
if mem < 4 * 1024 * 1024 or shutil.disk_usage('/opt').free < 40 * 1024**3:
    sys.exit('Phone setup needs at least 4 GiB RAM and 40 GiB free at /opt. Choose another computer or prepare storage first.')
# Check all reserved ports for either app, including local-only admin and proxy.
for port in (8090, 7443, 7444, 8787, 8791, 1411, 2283, 8780):
    try:
        with socket.socket(socket.AF_INET, socket.SOCK_STREAM) as s:
            s.bind(('0.0.0.0', port))
    except OSError:
        sys.exit(f'TCP {port} is occupied; stop and inspect the existing service.')
PYPORT
}
