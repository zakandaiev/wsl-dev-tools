@echo off
rem Runs wdt, the bash script next to this file, in the default WSL distro with this folder as the
rem working directory, so wdt behaves the same from cmd, PowerShell and WSL. See README.md.
setlocal EnableExtensions DisableDelayedExpansion
call :dir
rem The full path keeps cmd from running a wsl.exe in the current folder. A 32-bit process sees
rem SysWOW64 as System32, which has no wsl.exe, and reaches the real System32 as Sysnative.
set "WDT_WSL=%SystemRoot%\System32\wsl.exe"
if exist "%SystemRoot%\Sysnative\wsl.exe" set "WDT_WSL=%SystemRoot%\Sysnative\wsl.exe"
"%WDT_WSL%" --cd "%WDT_DIR%." --exec bash ./wdt %*
exit /b %errorlevel%

:dir
rem In a called label, %~dp0 is this file's folder even when cmd found "wdt" in quotes on PATH.
set "WDT_DIR=%~dp0"
exit /b
