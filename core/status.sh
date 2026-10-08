# wdt status: a table of modules and containers, from the rows of core/status.jq.

cmd_status() {
  no_args status "$@"
  need_jq
  need_docker
  local config=null containers table row name tone state address note width=6 color
  local -a rows
  if [[ -f $CONFIG ]]; then config=$(config_json 2>/dev/null) || config=null; fi
  containers=$(docker ps -a --filter "label=com.docker.compose.project=$PROJECT" \
    --format '{{.Label "com.docker.compose.service"}}\t{{.State}}\t{{.Status}}\t{{.Ports}}\t{{.Label "wdt.module"}}' |
    jq -R -s '[split("\n")[] | select(length > 0) | split("\t") | {service: .[0], state: .[1], status: .[2], ports: .[3], module: .[4]}]')
  table=$(jq -r --argjson containers "$containers" -f "$ROOT/core/status.jq" <<<"$config")
  [[ -z $table ]] || mapfile -t rows <<<"$table"
  for row in "${rows[@]}"; do
    name=${row%%$'\x1f'*}
    ((${#name} > width)) && width=${#name}
  done
  printf '%s%-*s  %-20s %s%s\n' "$DIM" "$width" MODULE STATE ADDRESS "$RESET"
  for row in "${rows[@]}"; do
    IFS=$'\x1f' read -r name tone state address note <<<"$row"
    case $tone in ok) color=$GREEN ;; warn) color=$YELLOW ;; err) color=$RED ;; *) color=$DIM ;; esac
    # Each state starts with a 3-byte symbol, and printf pads by bytes, not columns. Captured output
    # gets ASCII symbols, as in core/output.sh: PowerShell decodes it with a legacy code page.
    if [[ -t 1 ]]; then
      printf -v state '%-22s' "$state"
    else
      state=${state/●/*} state=${state/◐/"~"} state=${state/○/o} state=${state/◌/-}
      printf -v state '%-20s' "$state"
    fi
    printf '%-*s  %s%s%s %s%s\n' "$width" "$name" "$color" "$state" "$RESET" "$address" "${note:+  $DIM# $note$RESET}"
  done
  [[ $config != null || ! -f $CONFIG ]] || warn "config.json has a problem, so this shows only the containers: run wdt apply to see it"
}
