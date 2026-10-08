# Port conflicts: finds the container, WSL process or Windows program holding a module's port.

# Prints who holds port $1/$2 (e.g. 3306/tcp) on 127.0.0.1, or nothing when the port is free or
# held by a container of this project, which wdt apply replaces.
port_owner() {
  local port=$1 proto=$2 name project listeners cgroup unit='' exe package='' path uid user
  while IFS=$'\t' read -r name project; do
    [[ $project == "$PROJECT" ]] && return 0
    printf 'by the Docker container %s' "$name"
    return 0
  done < <(docker ps --filter "publish=$port/$proto" --format '{{.Names}}\t{{.Label "com.docker.compose.project"}}')

  # A listener in WSL, possibly in another distro: all distros share one network. A systemd
  # service shows in its cgroup, e.g. /system.slice/redis-server.service or
  # /system.slice/system-postgresql.slice/postgresql@16-main.service.
  listeners=$(ss -Hlnpe -"${proto:0:1}" "sport = :$port" 2>/dev/null |
    awk '$4 ~ /^(127\.0\.0\.1|0\.0\.0\.0|\*|\[::\]|\[::ffff:127\.0\.0\.1\]):[0-9]+$/') || true
  if [[ -n $listeners ]]; then
    cgroup=$(grep -o 'cgroup:[^ ]*' <<<"$listeners" | head -n 1) || true
    [[ ${cgroup#cgroup:} =~ ^/system\.slice/([^/]+/)*([^/]+\.service)(/.*)?$ ]] && unit=${BASH_REMATCH[2]}
    if [[ -n $unit && $(systemctl show -p LoadState --value "$unit" 2>/dev/null) == loaded ]]; then
      exe=$(systemctl show -p ExecStart --value "$unit" 2>/dev/null | sed -n 's/.*path=\([^ ;]*\).*/\1/p' | head -n 1) || true
      # With merged /usr a program has two paths, and dpkg -S knows only the packaged one:
      # /usr/bin/redis-server, but /sbin/ip.
      for path in "$exe" "${exe#/usr}" "/usr$exe"; do
        [[ -n $exe ]] || break
        package=$(dpkg -S "$path" 2>/dev/null | head -n 1 | cut -d: -f1) && [[ -n $package ]] && break
      done
      printf 'in WSL by the service %s%s (to stop it for good: sudo systemctl disable --now %s)' \
        "$unit" "${package:+ of the apt package $package}" "$unit"
    elif [[ -n $unit ]]; then
      printf 'by the service %s of another WSL distro' "$unit"
    else
      name=$(grep -o 'users:(("[^"]*"' <<<"$listeners" | head -n 1 | cut -d '"' -f 2) || true
      uid=$(grep -o 'uid:[0-9]*' <<<"$listeners" | head -n 1 | cut -d: -f2) || true
      user=$(getent passwd "${uid:-0}" | cut -d: -f1) || true
      if [[ -n $name ]]; then
        printf 'in WSL by %s' "$name"
      else
        printf 'in WSL by a program of the user %s, maybe in another distro' "${user:-root}"
      fi
    fi
    return 0
  fi

  windows_port_owner "$port" "$proto"
}

# Prints which Windows program listens on the port: it would get the connections from Windows
# instead of WSL. Reads WINDOWS_LISTENERS, set by check_ports. wslrelay.exe and wslhost.exe are WSL
# itself, which forwards WSL ports to Windows.
windows_port_owner() {
  local port=$1 proto=${2^^} pid name
  # In NAT mode WSL forwards only TCP, so a UDP port on Windows does not conflict.
  [[ $proto == TCP || $(networking_mode) != nat ]] || return 0
  for pid in $(awk -v proto="$proto" -v port="$port" '
    $1 == proto {
      n = split($2, part, ":"); host = substr($2, 1, length($2) - length(part[n]) - 1)
      if (part[n] == port && (host == "127.0.0.1" || host == "0.0.0.0" || host == "[::]" || host == "[::1]") &&
          (proto == "UDP" || $3 == "0.0.0.0:0" || $3 == "[::]:0")) print $NF
    }' <<<"${WINDOWS_LISTENERS:-}" | sort -u); do
    name=$(windows tasklist.exe /FI "PID eq $pid" /FO CSV /NH 2>/dev/null | tr -d '\r' | cut -s -d '"' -f 2) || true
    [[ ${name,,} == wslrelay.exe || ${name,,} == wslhost.exe ]] && continue
    # No name: the process has exited, but a child that inherited the socket may hold the port.
    printf 'on Windows by %s (PID %s)' "${name:-a program that may have just ended}" "$pid"
    return 0
  done
}

check_ports() {
  local port proto service owner line
  local -a taken=()
  local profile
  # Probe interop once here: port_owner runs in a subshell per port, where the result would be lost.
  interop_ok || true
  WINDOWS_LISTENERS=$(windows NETSTAT.EXE -ano 2>/dev/null | tr -d '\r') || WINDOWS_LISTENERS=''
  if [[ $(networking_mode) == nat ]] && profile=$(windows_dir USERPROFILE) &&
    [[ $(ini_get "$profile/.wslconfig" wsl2 localhostForwarding) == false ]]; then
    warn "localhostForwarding=false in .wslconfig keeps every port inside WSL: remove it, then run wsl --shutdown"
  fi
  while IFS=$'\t' read -r port proto service; do
    owner=$(port_owner "$port" "$proto")
    [[ -z $owner ]] || taken+=("port $port of $service is taken $owner")
  done < <(jq -r '.ports[] | [.port, .proto, .service] | @tsv' <<<"$1")
  ((${#taken[@]})) || return 0
  for line in "${taken[@]}"; do fail "$line"; done
  die "free the $( ((${#taken[@]} == 1)) && echo port || echo ports) or set another one in config.json, then run wdt apply again; wdt never stops other programs"
}
