# Windows interop from inside WSL: Windows programs, environment variables and networking.

# The WSL mount point of C:, normally /mnt/c. Windows programs run from there, since cmd.exe
# rejects a working directory inside WSL.
WIN_C=$(wslpath -u 'C:\' 2>/dev/null) || WIN_C=/mnt/c/
WIN_C=${WIN_C%/}
INTEROP=''

# Succeeds if WSL can run Windows programs. With interop off a call hangs, so the probe runs under
# timeout; INTEROP caches the result.
interop_ok() {
  if [[ -z $INTEROP ]]; then
    INTEROP=no
    [[ -f $WIN_C/Windows/System32/cmd.exe ]] &&
      [[ $(cd -- "$WIN_C/" && timeout 5 "$WIN_C/Windows/System32/cmd.exe" /d /c echo ok </dev/null 2>/dev/null | tr -d '\r') == ok ]] &&
      INTEROP=yes
  fi
  [[ $INTEROP == yes ]]
}

# Runs a System32 program, e.g. windows cmd.exe /c ver. Stdin is /dev/null: a Windows program
# would otherwise drain the caller's stdin, e.g. the rest of the list an enclosing loop reads.
windows() {
  local exe=$1
  shift
  interop_ok || return 127
  (cd -- "$WIN_C/" && "$WIN_C/Windows/System32/$exe" "$@" </dev/null)
}

# Runs a PowerShell script. Inputs are passed as environment variables listed in WSLENV.
powershell() {
  windows WindowsPowerShell/v1.0/powershell.exe -NoLogo -NoProfile -NonInteractive -ExecutionPolicy Bypass \
    -Command "\$ErrorActionPreference = 'Stop'; \$ProgressPreference = 'SilentlyContinue'; $1"
}

# Prints a Windows environment variable, e.g. USERPROFILE. cmd /u outputs UTF-16, which keeps
# non-ASCII text intact; !NAME! expands after parsing, so & or ^ in the value stay literal.
windows_env() { windows cmd.exe /d /u /v:on /c "echo(!$1!" | iconv -f UTF-16LE -t UTF-8 | tr -d '\r\n'; }

# Prints a folder from a Windows environment variable as a WSL path.
windows_dir() {
  local dir
  dir=$(windows_env "$1") && [[ -n $dir && $dir != "!$1!" ]] || return 1
  wslpath -u "$dir"
}

# Opens a file (WSL path) or URL with its default Windows app, or a file with Notepad when its type
# has no associated app (error 1155). Process.Start, unlike Start-Process, treats [ ] literally.
read -r -d '' OPEN_PS <<'PS' || true
try { [void][Diagnostics.Process]::Start($env:WDT_OPEN) }
catch {
  $e = $_.Exception
  while ($e.InnerException) { $e = $e.InnerException }
  if ($e.NativeErrorCode -ne 1155 -or -not (Test-Path -LiteralPath $env:WDT_OPEN)) { throw }
  [void][Diagnostics.Process]::Start('notepad.exe', '"' + $env:WDT_OPEN + '"')
}
PS

windows_open() {
  local flag=''
  [[ $1 == /* ]] && flag=/p
  WDT_OPEN=$1 WSLENV=WDT_OPEN$flag powershell "$OPEN_PS" >/dev/null 2>&1
}

distro() {
  if [[ -n ${WSL_DISTRO_NAME:-} ]]; then
    echo "$WSL_DISTRO_NAME"
  else
    wslpath -w / | sed -E 's/^\\\\[^\\]+\\([^\\]+).*/\1/'
  fi
}

networking_mode() {
  wslinfo --networking-mode 2>/dev/null || if [[ -e /sys/class/net/loopback0 ]]; then echo mirrored; else echo nat; fi
}

# Prints the IPv4 address at which containers reach Windows ({windows} in templates), or nothing
# when there is none, e.g. offline in mirrored mode.
windows_address() {
  case $(networking_mode) in
    nat) ip -4 route show default 2>/dev/null | awk '$1 == "default" { print $3; exit }' || true ;;
    mirrored) ip -4 route get 1.1.1.1 2>/dev/null | sed -n 's/.* src \([0-9.]*\).*/\1/p' || true ;;
  esac
}
