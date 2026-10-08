# wdt autostart: a Task Scheduler task that starts the WSL distro at sign-in.

# Registers the task. wslg.exe starts the distro without a window, and the sign-in trigger is for
# the current user only, so no admin rights are needed.
read -r -d '' AUTOSTART_PS <<'PS' || true
$me = [Security.Principal.WindowsIdentity]::GetCurrent().Name
$wsl = (Get-ItemProperty 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Lxss\MSI' -ErrorAction SilentlyContinue).InstallLocation
if (-not $wsl) { $wsl = Join-Path $env:ProgramFiles 'WSL' }
$action = New-ScheduledTaskAction -Execute (Join-Path $wsl 'wslg.exe') -Argument ('-d ' + $env:WDT_DISTRO + ' --shell-type none -- /bin/true')
$trigger = New-ScheduledTaskTrigger -AtLogOn -User $me
$settings = New-ScheduledTaskSettingsSet -AllowStartIfOnBatteries -DontStopIfGoingOnBatteries -ExecutionTimeLimit ([TimeSpan]::Zero) -MultipleInstances IgnoreNew
$principal = New-ScheduledTaskPrincipal -UserId $me -LogonType Interactive -RunLevel Limited
Register-ScheduledTask -TaskName $env:WDT_TASK -Action $action -Trigger $trigger -Settings $settings -Principal $principal -Description 'wsl-dev-tools: starts WSL, and with it the services, when you sign in' -Force | Out-Null
PS

autostart_registered() { windows schtasks.exe /Query /TN "$TASK" >/dev/null 2>&1; }

cmd_autostart() {
  (($# <= 1)) || die "usage: wdt autostart on|off"
  interop_ok || die "autostart needs Windows interop: set [interop] enabled=true in /etc/wsl.conf"
  local profile
  case ${1:-} in
    on)
      WDT_DISTRO=$(distro) WDT_TASK=$TASK WSLENV=WDT_DISTRO:WDT_TASK powershell "$AUTOSTART_PS" >/dev/null ||
        die "couldn't create the task $TASK in Task Scheduler"
      ok "autostart on: WSL starts the services when you sign in to Windows"
      profile=$(windows_dir USERPROFILE) || profile=''
      [[ $(ini_get "$profile/.wslconfig" general instanceIdleTimeout) == -1 ]] ||
        warn "without instanceIdleTimeout=-1 in .wslconfig WSL stops 15 s after it starts: run wdt install"
      ;;
    off)
      if autostart_registered; then
        windows schtasks.exe /Delete /TN "$TASK" /F >/dev/null
        ok "autostart off: the task $TASK is gone"
      else
        skip "autostart is already off"
      fi
      ;;
    '')
      if autostart_registered; then ok "autostart is on: the task $TASK starts WSL at sign-in"; else skip "autostart is off: wdt autostart on"; fi
      ;;
    *) die "usage: wdt autostart on|off" ;;
  esac
}
