# Config: loading config.json and turning it into a plan with core/plan.jq.

# Prints config.json without a UTF-8 BOM or CRs. Dies with the line and column of a syntax error.
config_json() {
  local text error count
  [[ -f $CONFIG ]] || die "config.json is missing: run wdt config to create it from the example"
  text=$(sed -e '1s/^\xEF\xBB\xBF//' -e 's/\r$//' -- "$CONFIG")
  [[ $text =~ [^[:space:]] ]] || die "config.json is empty"
  if ! count=$(jq -n '[inputs] | length' <<<"$text" 2>&1); then
    error=${count##*parse error: }
    error=${error#jq: error*: }
    die "config.json isn't valid JSON: $error"
  fi
  ((count == 1)) || die "config.json must hold one JSON object, it has $count values"
  printf '%s\n' "$text"
}

# Prints the plan for config.json (see core/plan.jq), or dies after reporting every problem found.
make_plan() {
  local config unc plan module source path
  local -a problems
  config=$(config_json)
  # Maps UNC "files" sources, e.g. \\wsl.localhost\Ubuntu-24.04\home\me\site, to WSL paths.
  unc=$(jq -r 'objects | .modules | objects | .[] | objects | .files | objects | keys[] | select(test("^(\\\\\\\\|//)"))' <<<"$config" |
    while IFS= read -r source; do
      jq -n --arg source "$source" --arg path "$(wslpath -u "$source" 2>/dev/null)" '{($source): $path} | with_entries(select(.value != ""))'
    done | jq -s 'add // {}')
  plan=$(jq --arg root "$ROOT" --arg mnt "${WIN_C%c}" --argjson unc "$unc" -f "$ROOT/core/plan.jq" <<<"$config")
  mapfile -t problems < <(jq -r '.errors[]' <<<"$plan")
  # A missing source is an error: by default Docker would create an empty folder in its place.
  while IFS= read -r -d '' module && IFS= read -r -d '' source && IFS= read -r -d '' path; do
    [[ -e $path ]] || problems+=("modules.$module.files: $source doesn't exist$([[ $path == "$source" ]] || printf ' (%s in WSL)' "$path")")
  done < <(jq -j '.binds[]? | .module, "\u0000", .source, "\u0000", .path, "\u0000"' <<<"$plan")
  if [[ $(jq -r '.compose."x-wdt".windows // false' <<<"$plan") == true ]]; then
    if [[ $(networking_mode) != @(nat|mirrored) ]]; then
      problems+=("{windows} works with the NAT and mirrored networking of WSL, and this one is $(networking_mode)")
    elif [[ -z $(windows_address) ]]; then
      problems+=("{windows}: WSL has no IPv4 route to Windows right now; is the network up?")
    elif [[ $(networking_mode) == mirrored ]]; then
      # In mirrored mode, containers reach the Windows address only with hostAddressLoopback=true.
      local profile
      profile=$(windows_dir USERPROFILE) || profile=''
      [[ $(ini_get "$profile/.wslconfig" experimental hostAddressLoopback) == true ]] ||
        warn "{windows} in mirrored networking needs hostAddressLoopback=true under [experimental] in .wslconfig, then wsl --shutdown"
    fi
  fi
  if ((${#problems[@]})); then
    local problem
    for problem in "${problems[@]}"; do fail "$problem"; done
    die "config.json has $(plural ${#problems[@]} problem), so nothing was changed"
  fi
  printf '%s\n' "$plan"
}
