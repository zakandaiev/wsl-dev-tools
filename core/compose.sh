# Compose project: the generated Compose file and the docker compose wrapper.

write_compose() {
  mkdir -p -- "${GENERATED%/*}"
  jq -e '.compose' <<<"$1" >"$GENERATED.tmp" || die "wdt couldn't write .wdt/compose.json"
  mv -f -- "$GENERATED.tmp" "$GENERATED"
}

# Writes .wdt/compose.json when it is missing (no apply yet) or damaged.
ensure_compose() {
  jq -e '.services and ."x-wdt"' "$GENERATED" >/dev/null 2>&1 && return 0
  need_jq
  local plan
  plan=$(make_plan)
  write_compose "$plan"
}

# Prints the dashboard settings, e.g. "true 7000", as of the last apply, else from config.json.
dashboard_settings() {
  if jq -e '."x-wdt".dashboard' "$GENERATED" >/dev/null 2>&1; then
    jq -r '."x-wdt".dashboard | "\(.enabled) \(.port)"' "$GENERATED"
  else
    config_json | jq -r '.dashboard | if type == "object" then . else {} end | "\(.enabled != false) \(.port | if type == "number" then floor else 7000 end)"'
  fi
}

# Runs docker compose on the project: the generated file, the dashboard and compose.override.yaml.
# A stray .env in the repo and COMPOSE_* variables that would alter the project are ignored.
compose() {
  local enabled=false port=7000 windows=false address=''
  local -a files=()
  if [[ -f $GENERATED ]]; then
    read -r enabled port windows < <(jq -r '."x-wdt" | "\(.dashboard.enabled) \(.dashboard.port) \(.windows // false)"' "$GENERATED" 2>/dev/null) ||
      die ".wdt/compose.json is damaged: run wdt apply"
    files+=(-f "$GENERATED")
    [[ $enabled == true ]] && files+=(-f "$DASHBOARD")
    [[ -f $OVERRIDE ]] && files+=(-f "$OVERRIDE")
    [[ $windows != true ]] || address=$(windows_address)
  fi
  # Without build attestations a rebuilt but unchanged image keeps its ID, so wdt update does not
  # recreate its container.
  env -u COMPOSE_FILE -u COMPOSE_PROJECT_NAME -u COMPOSE_PROFILES -u COMPOSE_ENV_FILES \
    -u COMPOSE_IGNORE_ORPHANS -u COMPOSE_REMOVE_ORPHANS COMPOSE_DISABLE_ENV_FILE=1 BUILDX_NO_DEFAULT_ATTESTATIONS=1 \
    WDT_ROOT="$ROOT" WDT_DASHBOARD_PORT="$port" WDT_WINDOWS="$address" \
    docker compose -p "$PROJECT" --project-directory "$ROOT" "${files[@]}" "$@"
}
