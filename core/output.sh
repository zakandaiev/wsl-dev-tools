# Terminal output: status marks, colors and message helpers.

# Unicode marks and colors on a terminal only. PowerShell decodes captured output with a legacy
# code page, which would garble the Unicode marks.
if [[ -t 1 ]]; then
  OK_MARK=✓ SKIP_MARK=· FAIL_MARK=✕
else
  OK_MARK=+ SKIP_MARK=- FAIL_MARK=x
fi
if [[ -t 1 && -z ${NO_COLOR:-} ]]; then
  GREEN=$'\e[32m' YELLOW=$'\e[33m' RED=$'\e[31m' DIM=$'\e[2m' BOLD=$'\e[1m' RESET=$'\e[0m'
else
  GREEN='' YELLOW='' RED='' DIM='' BOLD='' RESET=''
fi

ok() { printf '%s%s%s %s\n' "$GREEN" "$OK_MARK" "$RESET" "$*"; }
skip() { printf '%s%s %s%s\n' "$DIM" "$SKIP_MARK" "$*" "$RESET"; }
warn() { printf '%s!%s %s\n' "$YELLOW" "$RESET" "$*" >&2; }
fail() { printf '%s%s%s %s\n' "$RED" "$FAIL_MARK" "$RESET" "$*" >&2; }
die() {
  fail "$@"
  exit 1
}
plural() { if (($1 == 1)); then printf '%s %s' "$1" "$2"; else printf '%s %ss' "$1" "$2"; fi; }
no_args() {
  local command=$1
  shift
  (($# == 0)) || die "wdt $command takes no arguments, see wdt help"
}
