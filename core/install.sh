# wdt install: WSL settings, systemd, Docker Engine, jq and the wdt command in WSL and Windows.

NEEDS_RESTART=0
APT_UPDATED=0

as_root() { if ((EUID == 0)); then "$@"; else sudo "$@"; fi; }

apt_install() {
  if ((!APT_UPDATED)); then
    as_root apt-get update -qq
    APT_UPDATED=1
  fi
  # Unlike apt, apt-get does not wait for the dpkg lock, e.g. while unattended-upgrades holds it.
  as_root env DEBIAN_FRONTEND=noninteractive apt-get -o DPkg::Lock::Timeout=300 install -y -qq "$@" >/dev/null
}

wsl_version() { wslinfo --version 2>/dev/null || wslinfo --wsl-version 2>/dev/null || echo 0; }

# Sets instanceIdleTimeout=-1 in %UserProfile%\.wslconfig, so WSL, and with it the services, keeps
# running without a terminal.
install_wslconfig() {
  local profile file content booted
  if ! profile=$(windows_dir USERPROFILE); then
    warn ".wslconfig: can't find your Windows profile; set instanceIdleTimeout=-1 under [general] in %UserProfile%\\.wslconfig yourself"
    return 0
  fi
  file=$profile/.wslconfig
  if [[ $(ini_get "$file" general instanceIdleTimeout) == -1 ]]; then
    skip ".wslconfig: WSL keeps running without a terminal"
  else
    content=$(ini_set "$file" general instanceIdleTimeout -1)
    printf '%s\n' "$content" >"$file"
    ok ".wslconfig: instanceIdleTimeout=-1 under [general], so WSL keeps running without a terminal"
  fi
  # WSL reads .wslconfig only when it starts, so a file changed since boot is not in effect yet.
  booted=$(($(date +%s) - $(cut -d . -f 1 /proc/uptime)))
  (($(stat -c %Y -- "$file") < booted)) || NEEDS_RESTART=1
}

# Enables systemd in /etc/wsl.conf for the Docker service. Returns 1 when WSL has to restart first.
install_systemd() {
  local file=/etc/wsl.conf content
  if [[ -d /run/systemd/system ]]; then
    skip "systemd: running"
    return 0
  fi
  if [[ $(ini_get "$file" boot systemd) != true ]]; then
    content=$(ini_set "$file" boot systemd true)
    printf '%s\n' "$content" | as_root tee "$file" >/dev/null || die "couldn't write $file"
    ok "systemd: turned on in $file"
  fi
  warn "systemd starts with WSL: run wsl --shutdown in PowerShell or cmd, then run install again in this folder to finish"
  return 1
}

install_docker() {
  local id codename installed
  id=$(. /etc/os-release && echo "${ID:-}")
  codename=$(. /etc/os-release && echo "${UBUNTU_CODENAME:-${VERSION_CODENAME:-}}")
  if command -v docker >/dev/null; then need_docker_config; fi
  if command -v docker >/dev/null && docker compose version >/dev/null 2>&1; then
    skip "Docker: $(docker --version | cut -d , -f 1) with Compose $(docker compose version --short)"
    if ! systemctl cat docker.service >/dev/null 2>&1; then
      # Docker Desktop's WSL integration and the snap package provide no docker.service.
      [[ $(docker info --format '{{.OperatingSystem}}' 2>/dev/null) != *'Docker Desktop'* ]] ||
        die "docker here comes from Docker Desktop, and wdt needs Docker Engine in WSL: turn off the WSL integration of Docker Desktop for this distro, then run wdt install again"
      warn "Docker: there is no docker.service, so make sure that Docker starts with WSL"
    elif ! systemctl is-enabled --quiet docker.service || ! systemctl is-active --quiet docker.service; then
      as_root systemctl enable --now docker.service docker.socket >/dev/null
      ok "Docker: the service is on and starts with WSL"
    fi
    return 0
  fi
  if command -v docker >/dev/null; then
    if dpkg -s docker-ce >/dev/null 2>&1; then
      die "Docker has no Compose plugin: sudo apt-get install docker-compose-plugin"
    fi
    case $id in
      ubuntu) die "Docker has no Compose plugin: sudo apt-get install docker-compose-v2" ;;
      debian) die "Docker has no Compose plugin: on Debian 13 or newer, sudo apt-get install docker-compose; Debian 12 has none, so sudo apt-get remove docker.io, then run wdt install again" ;;
      *) die "Docker has no Compose plugin: install it, see https://docs.docker.com/compose/install/linux/" ;;
    esac
  fi
  [[ $id == ubuntu || $id == debian ]] ||
    die "wdt install sets up Docker on Ubuntu and Debian, and $(distro) is neither: make Ubuntu the default WSL distro (wsl -l -v lists them, wsl --set-default <name> picks one) and run wdt install again, or install Docker Engine here yourself: https://docs.docker.com/engine/install/"
  # Packages that conflict with Docker's own, as its install docs list them. dpkg-query fails when
  # any of them is unknown, the usual case here.
  installed=$({ dpkg-query -W -f='${db:Status-Abbrev} ${Package}\n' docker.io docker-compose docker-compose-v2 docker-doc docker-buildx podman-docker 2>/dev/null || true; } | awk '$1 ~ /^.i/ { print $2 }' | xargs)
  [[ -z $installed ]] || die "remove these packages first, they clash with Docker's own: sudo apt-get remove $installed"
  # Docker's apt repository, set up as in https://docs.docker.com/engine/install/ubuntu/
  skip "Docker: installing from Docker's apt repository, which takes a minute or two"
  apt_install ca-certificates curl
  if ! grep -rqsE --include='*.list' --include='*.sources' '^[[:space:]]*[^#[:space:]].*download\.docker\.com/linux' /etc/apt/sources.list /etc/apt/sources.list.d/; then
    as_root install -m 0755 -d /etc/apt/keyrings
    as_root curl -fsSL "https://download.docker.com/linux/$id/gpg" -o /etc/apt/keyrings/docker.asc
    as_root chmod a+r /etc/apt/keyrings/docker.asc
    printf 'Types: deb\nURIs: https://download.docker.com/linux/%s\nSuites: %s\nComponents: stable\nArchitectures: %s\nSigned-By: /etc/apt/keyrings/docker.asc\n' \
      "$id" "$codename" "$(dpkg --print-architecture)" | as_root tee /etc/apt/sources.list.d/docker.sources >/dev/null
    APT_UPDATED=0
  fi
  apt_install docker-ce docker-ce-cli containerd.io docker-buildx-plugin docker-compose-plugin
  as_root systemctl enable --now docker.service docker.socket >/dev/null
  ok "Docker: installed $(docker --version | cut -d , -f 1) with Compose $(docker compose version --short)"
}

install_jq() {
  if command -v jq >/dev/null; then
    skip "jq: $(jq --version)"
  else
    apt_install jq
    ok "jq: installed $(jq --version)"
  fi
}

# Adds the user to the docker group for docker without sudo. Every new WSL process gets the group,
# so no restart is needed.
install_group() {
  local user
  user=$(id -un)
  if ((EUID == 0)); then
    skip "docker group: root needs none"
  elif id -nG "$user" | tr ' ' '\n' | grep -qx docker; then
    skip "docker group: $user is in it"
  else
    as_root usermod -aG docker "$user"
    ok "docker group: added $user; WSL terminals that are open now need a restart to see it"
  fi
}

# Adds the folder in WDT_DIR to the user Path of Windows. %VARIABLES% in the Path stay unexpanded,
# and Explorer is notified, so new terminals get the change.
read -r -d '' PATH_PS <<'PS' || true
$dir = $env:WDT_DIR.TrimEnd('\')
$key = [Microsoft.Win32.Registry]::CurrentUser.CreateSubKey('Environment')
try {
  $old = [string]$key.GetValue('Path', '', 'DoNotExpandEnvironmentNames')
  $kind = if ($key.GetValueNames() -contains 'Path') { $key.GetValueKind('Path') } else { 'ExpandString' }
  if ($kind -ne 'String') { $kind = 'ExpandString' }
  foreach ($entry in $old.Split(';')) {
    if ($entry.Trim() -and [Environment]::ExpandEnvironmentVariables($entry.Trim()).TrimEnd('\') -ieq $dir) { 'present'; exit }
  }
  $new = if ($old -eq '' -or $old.EndsWith(';')) { $old + $dir } else { $old + ';' + $dir }
  $key.SetValue('Path', $new, $kind)
} finally { $key.Close() }
# Removing a nonexistent variable makes .NET broadcast WM_SETTINGCHANGE to all windows.
[Environment]::SetEnvironmentVariable('WDT_PATH_CHANGED', $null, 'User')
'added'
PS

install_path() {
  local dir shim result
  dir=$(wslpath -w "$ROOT")
  if [[ $dir == '\\'* ]]; then
    # The repo is inside WSL. A \\wsl.localhost folder in the Path would start WSL on every
    # command lookup, so a wdt.cmd in %LOCALAPPDATA% runs /usr/local/bin/wdt (made by install_link)
    # instead and holds no repo path.
    shim=$(windows_dir LOCALAPPDATA) || {
      warn "Windows Path: can't find %LOCALAPPDATA%; run wdt from WSL"
      return 0
    }
    shim=$shim/wsl-dev-tools
    mkdir -p -- "$shim"
    printf '%s\r\n' '@echo off' 'rem Written by wdt install: runs wdt in WSL.' \
      'setlocal EnableExtensions DisableDelayedExpansion' \
      'set "WDT_WSL=%SystemRoot%\System32\wsl.exe"' \
      'if exist "%SystemRoot%\Sysnative\wsl.exe" set "WDT_WSL=%SystemRoot%\Sysnative\wsl.exe"' \
      "\"%WDT_WSL%\" -d $(distro) --exec bash /usr/local/bin/wdt %*" 'exit /b %errorlevel%' >"$shim/wdt.cmd"
    dir=$(wslpath -w "$shim")
  fi
  if [[ $dir == *';'* ]]; then
    warn "Windows Path: $dir has a ; in it, which the Path can't hold: move the repo to run wdt from any folder"
    return 0
  fi
  if ! result=$(WDT_DIR=$dir WSLENV=WDT_DIR powershell "$PATH_PS" 2>/dev/null | tr -d '\r'); then
    warn "Windows Path: couldn't add $dir; add it yourself to run wdt from any folder"
  elif [[ $result == present ]]; then
    skip "Windows Path: has $dir"
  else
    ok "Windows Path: added $dir, so new terminals know wdt"
  fi
}

install_link() {
  local link=/usr/local/bin/wdt
  chmod +x -- "$ROOT/wdt" 2>/dev/null || true
  if [[ $(readlink -f -- "$link" 2>/dev/null) == "$ROOT/wdt" ]]; then
    skip "WSL: $link runs this wdt"
  else
    as_root ln -sfn -- "$ROOT/wdt" "$link"
    ok "WSL: $link runs this wdt"
  fi
}

install_config() {
  if [[ -f $CONFIG ]]; then
    skip "config.json: exists"
  else
    cp -- "$EXAMPLE" "$CONFIG"
    ok "config.json: created from config.example.json"
  fi
}

cmd_install() {
  no_args install "$@"
  local version
  [[ -e /proc/sys/fs/binfmt_misc/WSLInterop || -n ${WSL_DISTRO_NAME:-} ]] || die "wdt install runs inside WSL"
  [[ $(networking_mode) != wsl1 ]] || die "this distro runs on WSL 1: switch it with wsl --set-version $(distro) 2"
  version=$(wsl_version)
  version_at_least 2.5.7 "$version" || die "WSL $version is too old: run wsl --update"
  interop_ok || die "WSL can't run Windows programs: set [interop] enabled=true in /etc/wsl.conf, then run wsl --shutdown"
  [[ -z ${SUDO_USER:-} || $SUDO_USER == root ]] || die "run wdt install without sudo: it uses sudo itself where needed, and sets things up for you"
  skip "WSL distro: $(distro)"
  ((EUID == 0)) || skip "some steps run with sudo, which may ask for your password"
  install_wslconfig
  install_systemd || return 0
  install_docker
  install_jq
  install_group
  install_link
  install_path
  install_config
  if ((NEEDS_RESTART)); then
    warn "run wsl --shutdown once in PowerShell or cmd, so that WSL keeps running without a terminal; then wdt apply"
  else
    ok "ready: wdt config to choose the modules, then wdt apply"
  fi
}
