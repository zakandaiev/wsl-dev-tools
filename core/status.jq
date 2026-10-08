# wdt status: rows (name, tone, state, address, note) from config.json and the containers.
# Run by cmd_status with $containers. Input: config.json, or null if missing or not valid JSON.

def health: (.status | capture("\\((?<h>healthy|unhealthy|health: starting)\\)")? | .h) // "" | sub("health: "; "");
# Host ports of a container. docker ps shows a range as 127.0.0.1:9000-9001->9000-9001/tcp.
def published: [.ports | scan("([0-9]+)(?:-([0-9]+))?->") | (.[0] | tonumber) as $a | range($a; (.[1] // .[0] | tonumber) + 1) | tostring] | unique_by(tonumber);
def address($ports): if $ports == [] then "" else "127.0.0.1:" + ($ports | join(", ")) end;
def main_port: .ports | if type == "array" and length > 0 and (.[0] | type) == "string" then .[0] | split(":")[0] else null end;

def state($enabled):
  if . == null then (if $enabled then ["warn", "◌ not created"] else ["off", "○ off"] end)
  elif .state == "running" then
    health as $h
    | if $h == "starting" then ["warn", "◐ starting"]
      elif $h == "unhealthy" then ["err", "● running, unhealthy"]
      elif $h == "healthy" then ["ok", "● running, healthy"]
      else ["ok", "● running"] end
  elif .state == "restarting" then ["warn", "◐ restarting"]
  elif .state == "paused" then ["warn", "◐ paused"]
  elif .state == "created" then ["warn", "○ created"]
  elif $enabled then ["err", "○ \(if .state == "dead" then "dead" else "stopped" end)"]
  else ["off", "○ stopped"] end;

($containers | map({key: .service, value: .}) | from_entries) as $byService
| (type == "object" and (.modules | type) == "object") as $known
| (if $known then .modules else {} end) as $mods
| (if $known and (.dashboard | type) == "object" then .dashboard else {} end) as $dash
| [
    ($mods | to_entries[] | select(.key != "dashboard" and (.value | type) == "object")
      | .key as $name | .value as $m | ($m.enabled != false) as $enabled | $byService[$name] as $c
      | ($c | state($enabled)) as $s
      | [$name, $s[0], $s[1],
         address(($c // {ports: ""} | published) | if . == [] then [$m | main_port | select(.)] else . end),
         (if $c == null then (if $enabled then "run wdt apply" else "" end)
          elif $enabled | not then "off in the config: wdt apply removes it, data stays"
          elif ($c | published) != [] and ($m | main_port) != null and (($c | published) | index($m | main_port) | not) then "the config says port \($m | main_port): run wdt apply"
          elif $s[0] == "err" then "see wdt logs \($name)"
          else "" end)]),
    ($byService.dashboard as $c | ($dash.enabled != false) as $enabled
      | ($c | state($enabled)) as $s
      | ["dashboard", $s[0], $s[1],
         (if $c then address($c | published) else address([$dash.port | if type == "number" then floor else 7000 end | tostring]) end),
         (if $c == null and $enabled then "run wdt apply"
          elif $c and ($enabled | not) then "off in the config: wdt apply removes it"
          else "" end)]),
    ($containers[] | select(.service != "dashboard" and ($mods[.service] | type) != "object")
      | state(true) as $s
      | [.service, (if .module != "" and $known then "warn" else $s[0] end), $s[1], address(published),
         (if .module == "" then "from compose.override.yaml"
          elif $known then "deleted from the config: wdt apply removes it, data stays"
          else "" end)])
  ]
| .[] | join("\u001f")
