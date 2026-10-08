# Checks for the tools wdt depends on: jq, Docker Engine and Docker Compose.

need_jq() {
  command -v jq >/dev/null || die "jq is missing: run wdt install"
  version_at_least 1.6 "$(jq --version | sed 's/^jq-//')" || die "$(jq --version) is too old, wdt needs jq 1.6 or newer"
}

# The generated files need Docker Engine 25 and Compose 2.24 (both from January 2024) or newer.
need_docker() {
  local compose engine
  command -v docker >/dev/null || die "Docker isn't installed: run wdt install"
  need_docker_config
  compose=$(docker compose version --short 2>/dev/null) || die "Docker Compose isn't installed: run wdt install"
  if ! engine=$(docker info --format '{{.ServerVersion}}' 2>&1); then
    case $engine in
      *'permission denied while trying to connect'*) die "no access to Docker: open a new terminal, so that your membership in the docker group applies" ;;
      *) die "Docker isn't running: start it with sudo systemctl start docker" ;;
    esac
  fi
  version_at_least 25 "$engine" || die "Docker Engine $engine is too old, wdt needs 25 or newer: update it with apt"
  version_at_least 2.24 "${compose#v}" || die "Docker Compose $compose is too old, wdt needs 2.24 or newer: update it with apt"
}

# A ~/.docker created by root (e.g. sudo -E docker login) hides every CLI plugin, including Compose.
need_docker_config() {
  # ~, unlike $HOME, resolves even when HOME is unset, e.g. in a systemd service.
  local dir=${DOCKER_CONFIG:-~/.docker}
  [[ ! -e $dir || -x $dir ]] || die "docker can't open $dir, so it finds no plugins such as Compose: make it yours with sudo chown -R $(id -un): $dir"
}

# Succeeds if version $2 is $1 or newer.
version_at_least() { [[ $(printf '%s\n' "$1" "$2" | sort -V | head -n 1) == "$1" ]]; }
