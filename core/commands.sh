# Console commands: help, apply, start, stop, logs, update, down, purge, compose, config, open.

cmd_help() {
  cat <<EOF
${BOLD}wdt${RESET}: local development services in Docker inside WSL 2. Edit config.json, then run wdt apply.

Usage: wdt <command>

  install            set up WSL, Docker and the wdt command; safe to run again
  config             open config.json, copying it from config.example.json first
  apply              bring containers in line with config.json
  start              start all enabled modules
  stop               stop all modules until wdt start or the next WSL start; data stays
  status             show modules, ports and health
  logs <module>      follow a module's log
  open               open the dashboard in your browser
  update             pull newer images for your tags, then apply
  down               remove all containers until the next apply; data stays
  purge <module>     delete a module's data (asks first)
  autostart on|off   start WSL, and with it the services, when you sign in to Windows
  compose ...        run docker compose on this project

Docs: $DOCS
EOF
}

cmd_apply() {
  no_args apply "$@"
  need_jq
  local plan
  plan=$(make_plan)
  need_docker
  check_ports "$plan"
  write_compose "$plan"
  up
}

# Creates, recreates and removes containers to match the Compose files.
up() {
  local services enabled
  services=$(jq '.services | length' "$GENERATED")
  enabled=$(jq -r '."x-wdt".dashboard.enabled' "$GENERATED")
  # Compose needs at least one service; with none, the project is taken down instead.
  if ((services == 0)) && [[ $enabled != true && ! -f $OVERRIDE ]]; then
    compose down --remove-orphans
    ok "no modules are on, so no containers run; data stays"
    return 0
  fi
  compose up -d --remove-orphans
  warn_unnamed_volumes
  echo
  cmd_status
}

# Warns about image VOLUMEs that "data" does not cover: Docker puts them in anonymous volumes,
# which a new container does not get back.
warn_unnamed_volumes() {
  local service volume path
  local -a ids
  mapfile -t ids < <(docker ps -aq --filter "label=com.docker.compose.project=$PROJECT")
  ((${#ids[@]})) || return 0
  while read -r service volume path; do
    [[ ${#volume} == 64 && $volume =~ ^[0-9a-f]+$ ]] || continue
    warn "$service keeps $path in an unnamed volume, which its next container won't get: set \"data\": \"$path\" to keep it"
  done < <(docker inspect --format '{{range .Mounts}}{{if eq .Type "volume"}}{{index $.Config.Labels "com.docker.compose.service"}} {{.Name}} {{.Destination}}{{"\n"}}{{end}}{{end}}' "${ids[@]}")
}

cmd_start() {
  no_args start "$@"
  need_docker
  if [[ -z $(docker ps -aq --filter "label=com.docker.compose.project=$PROJECT") ]]; then
    skip "no containers yet, so start works like apply"
    cmd_apply
    return 0
  fi
  ensure_compose
  compose start
  echo
  cmd_status
}

cmd_stop() {
  no_args stop "$@"
  need_docker
  ensure_compose
  compose stop
  ok "stopped until wdt start or the next WSL start; data stays"
}

cmd_logs() {
  (($# == 1)) || die "usage: wdt logs <module>"
  need_docker
  ensure_compose
  [[ -n $(compose ps -a -q "$1" 2>/dev/null) ]] || die "$1 has no container: is it on in config.json, and did you run wdt apply?"
  compose logs -f --tail 200 --no-log-prefix "$1"
}

cmd_update() {
  no_args update "$@"
  need_jq
  local plan
  plan=$(make_plan)
  need_docker
  check_ports "$plan"
  write_compose "$plan"
  compose pull --ignore-buildable
  if [[ $(compose config --format json | jq '[.services[] | select(.build)] | length') != 0 ]]; then
    compose build --pull
  fi
  up
}

cmd_down() {
  no_args down "$@"
  need_docker
  ensure_compose
  compose down --remove-orphans
  ok "containers removed until the next wdt apply or wdt start; data stays"
}

cmd_purge() {
  (($# == 1)) || die "usage: wdt purge <module>"
  local name=$1 volume answer
  local -a containers
  [[ $name =~ ^[a-z0-9][a-z0-9-]*$ ]] || die "there is no module $name"
  volume=${PROJECT}_${name}_data
  need_docker
  docker volume inspect "$volume" >/dev/null 2>&1 || die "$name has no data: there is no volume $volume"
  printf '%s!%s This deletes all data of %s, the volume %s, for good. Delete it? [y/N] ' "$YELLOW" "$RESET" "$name" "$volume"
  read -r answer || answer=''
  # Answers piped from cmd or PowerShell end in CRLF.
  answer=${answer//[$'\r'[:space:]]/}
  if [[ ${answer,,} != y && ${answer,,} != yes ]]; then
    skip "nothing was deleted"
    return 0
  fi
  # docker volume rm fails while any container uses the volume, even a stopped one.
  mapfile -t containers < <(docker ps -aq --filter "volume=$volume")
  ((${#containers[@]} == 0)) || docker rm -f "${containers[@]}" >/dev/null
  docker volume rm "$volume" >/dev/null
  ok "deleted the data of $name: wdt apply creates its container again, with an empty volume"
}

cmd_compose() {
  need_docker
  ensure_compose
  compose "$@"
}

cmd_config() {
  no_args config "$@"
  if [[ ! -f $CONFIG ]]; then
    cp -- "$EXAMPLE" "$CONFIG"
    ok "created config.json from config.example.json"
  fi
  if windows_open "$CONFIG"; then
    ok "opened config.json: after you save it, run wdt apply"
  else
    skip "edit $CONFIG, then run wdt apply"
  fi
}

cmd_open() {
  no_args open "$@"
  need_jq
  local enabled port url
  read -r enabled port < <(dashboard_settings)
  [[ $enabled == true ]] || die "the dashboard is off: config.json has \"dashboard\": { \"enabled\": false }"
  url=http://$HOST:$port
  if windows_open "$url"; then ok "opened $url"; else skip "open $url in your browser"; fi
}
