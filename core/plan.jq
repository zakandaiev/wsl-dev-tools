# Config plan: validates config.json and turns it into {errors, binds, ports, compose}, filling
# templates first. dashboard/index.html reads the config the same way: keep the two in step.
# Run by make_plan in core/config.sh with $root (the repo in WSL), $mnt (the parent of the drive
# mounts, e.g. /mnt/) and $unc (UNC "files" sources, e.g. \\wsl.localhost\..., mapped to WSL paths).

def scalar: type == "string" or type == "number" or type == "boolean";
def key_path($k): if ($k | tostring | test("^[A-Za-z_][A-Za-z0-9_-]*\\z")) then ".\($k)" else "[\($k | tojson)]" end;
def dedupe: reduce .[] as $x ([]; if any(.[]; . == $x) then . else . + [$x] end);

# Validation regexes end in \z, not $: in jq, $ also matches before a trailing newline.
def port_re: "^(?<host>[1-9][0-9]{0,4}):(?<container>[1-9][0-9]{0,4})(/(?<proto>tcp|udp))?\\z";
# Matches {path} and {path|filter}, but not ${NAME} (left to the shell) or \{ (a literal {).
def template_re: "(?<![$\\\\])\\{(?<path>[A-Za-z0-9_.-]+)(?:\\|(?<filter>[A-Za-z0-9_]+))?\\}";
# Drops the \ of \{ before template-shaped text; any other \{ stays, as in sed's \{3\}.
def unescape: gsub("\\\\(?=\\{[A-Za-z0-9_.-]+(\\|[A-Za-z0-9_]+)?\\})"; "");
def module_keys: ["enabled", "image", "ports", "env", "command", "data", "files", "healthcheck", "needs", "snippets", "compose"];
# Placeholder for {windows}: it becomes ${WDT_WINDOWS}, which Compose fills on every run. It holds
# no NUL, since jq 1.6's contains stops at one.
def windows_mark: "\u001fWDT_WINDOWS\u001f";

# Follows a template path's keys through objects and arrays (numeric keys); null if absent.
def dig($keys):
  reduce $keys[] as $k (.;
    if type == "object" then .[$k]
    elif type == "array" and ($k | test("^[0-9]+$")) then .[$k | tonumber]
    else null end);

# Splits a command string into arguments at whitespace. Only quotes group words; nothing else is
# special, whereas Compose would cut the string at ; & | < >. Null when a quote is unpaired.
def split_args:
  [scan("\"[^\"]*\"|'[^']*'|\\s+|[^\\s\"']+|[\"']")] as $tokens
  | if any($tokens[]; . == "\"" or . == "'") then null
    else reduce ($tokens[], " ") as $t ({args: [], word: null};
      if $t | test("^\\s+$") then (if .word != null then .args += [.word] | .word = null else . end)
      else .word = (.word // "") + ($t | if test("^[\"']") then .[1:-1] else . end) end)
    | .args end;

# |url keeps the {windows} placeholder whole: the IPv4 address it stands for needs no escaping.
def apply_filter($name):
  if $name == "url" then split(windows_mark) | map(@uri) | join(windows_mark)
  elif $name == "env" then (if test("^[A-Za-z0-9_.@%+=:,/-]*\\z") then . else "\"" + gsub("(?<c>[\\\\\"])"; "\\\(.c)") + "\"" end)
  else gsub("(?<c>[\\\\'])"; "\\\(.c)") end;

# Converts a Compose map written as a NAME=value list to an object. Anything else passes through
# for Compose to validate.
def as_map:
  if type == "array" then map(tostring | split("=") | {key: .[0], value: (if length > 1 then .[1:] | join("=") else null end)}) | from_entries
  else . end;

# {port}: the port on Windows from a module's first "ports" entry.
def main_port($mods; $name):
  $mods[$name].ports | if type == "array" and length > 0 and (.[0] | type) == "string" then .[0] | split(":")[0] else null end;

# Resolves a template path to {owner, value}: {host}, {port}, {name}, {windows}, a key of the
# module itself ({env.NAME}) or of another module ({mariadb.env.NAME}, {mariadb.port}). Templates
# inside the value resolve against the owner.
def lookup($mods; $path; $self):
  ($path | split(".")) as $keys
  | if ($keys | length) == 1 and ($keys[0] | IN("host", "port", "name", "windows")) then
      {owner: $self, value: (
        if $keys[0] == "host" then "127.0.0.1"
        elif $keys[0] == "name" then $self
        elif $keys[0] == "port" then main_port($mods; $self)
        else windows_mark end)}
    elif $mods[$self] | has($keys[0]) then {owner: $self, value: ($mods[$self] | dig($keys))}
    elif ($mods[$keys[0]] | type) == "object" then
      if $keys[1:] == ["port"] then {owner: $keys[0], value: main_port($mods; $keys[0])}
      elif $keys[1:] == ["name"] then {owner: $keys[0], value: $keys[0]}
      else {owner: $keys[0], value: ($mods[$keys[0]] | dig($keys[1:]))} end
    else {owner: $self, value: null} end;

# Fills the templates in a string. Outputs {text, errors}.
def fill($mods; $self; $depth):
  . as $s
  | reduce match(template_re; "g") as $m ({text: "", at: 0, errors: []};
      ($m.captures | map({key: .name, value: .string}) | from_entries) as $c
      | lookup($mods; $c.path; $self) as $found
      | .text += $s[.at:$m.offset]
      | .at = $m.offset + $m.length
      | if ($found.value | scalar | not) then
          .text += $m.string | .errors += ["{\($c.path)} points to nothing"]
        elif $c.filter != null and ($c.filter | IN("url", "env", "php") | not) then
          .text += $m.string | .errors += ["{\($c.path)|\($c.filter)}: there is no filter |\($c.filter), only |url, |env and |php"]
        elif $c.filter != null and $found.value == windows_mark then
          .text += $m.string | .errors += ["{windows|\($c.filter)}: {windows} takes no filter"]
        elif $depth >= 5 then
          .text += $m.string | .errors += ["{\($c.path)}: the templates point to each other in a loop"]
        else
          ($found.value | tostring | fill($mods; $found.owner; $depth + 1)) as $inner
          # A filter encodes the value the container sees, so \{ is unescaped first.
          | .text += ($inner.text | if $c.filter then unescape | apply_filter($c.filter) else . end)
          | .errors += $inner.errors
        end)
  | .text += $s[.at:]
  | {text, errors};

# Fills every string inside a value. Outputs {value, errors}; $at prefixes error messages.
def fill_all($mods; $self; $at):
  if type == "string" then
    fill($mods; $self; 0) | {value: (.text | unescape), errors: [.errors[] | "\($at): \(.)"]}
  elif type == "array" then
    [to_entries[] | .key as $i | .value | fill_all($mods; $self; "\($at)[\($i)]")]
    | {value: map(.value), errors: map(.errors[])}
  elif type == "object" then
    [to_entries[] | .key as $k | {key: $k, filled: (.value | fill_all($mods; $self; $at + key_path($k)))}]
    | {value: (map({key, value: .filled.value}) | from_entries), errors: map(.filled.errors[])}
  else {value: ., errors: []} end;

def check_top:
  [ (keys_unsorted - ["$schema", "dashboard", "modules"])[] | "\(.): unknown key, the config has \"dashboard\" and \"modules\"" ]
  + (if has("dashboard") | not then []
     elif (.dashboard | type) != "object" then ["dashboard must be an object, e.g. { \"port\": 7000 }"]
     else .dashboard | [
       ((keys_unsorted - ["enabled", "port"])[] | "dashboard\(key_path(.)): unknown key, the dashboard has \"enabled\" and \"port\""),
       (if has("enabled") and (.enabled | type) != "boolean" then "dashboard.enabled must be true or false" else empty end),
       (if has("port") and (.port | type != "number" or . != floor or . < 1 or . > 65535) then "dashboard.port must be a number from 1 to 65535" else empty end)
     ] end)
  + [ .modules | to_entries[] | ("modules" + key_path(.key)) as $at
      | if .key == "dashboard" then "\($at): the built-in dashboard has this name, pick another one"
        elif .key | test("^[a-z0-9][a-z0-9-]*\\z") | not then "\($at): a module name may have lowercase letters, digits and -"
        elif .value | type != "object" then "\($at) must be an object, e.g. { \"image\": \"postgres:18\" }"
        elif .value | has("enabled") and (.enabled | type) != "boolean" then "\($at).enabled must be true or false"
        elif .value.image | type != "string" or (test("^\\S+\\z") | not) then "\($at).image is required: an image with a tag, e.g. \"postgres:18\""
        else empty end ];

# $m is the module with its templates filled; $mods holds the raw modules.
def check_module($mods; $name; $m):
  ("modules" + key_path($name)) as $at
  | [
      (($m | keys_unsorted) - module_keys)[] | "\($at)\(key_path(.)): unknown key, a module has \(module_keys | join(", "))"
    ]
  + (if $m | has("ports") | not then []
     elif $m.ports | type != "array" then ["\($at).ports must be a list, e.g. [\"5432:5432\"]"]
     elif any($mods[$name].ports[]; type == "string" and test(template_re)) then ["\($at).ports can't use templates: the dashboard and wdt status read ports as they are written"]
     else [ $m.ports | to_entries[] | .key as $i | .value
       | if type != "string" or (test(port_re) | not) then "\($at).ports[\($i)]: \(tojson) must look like \"5432:5432\": the port on Windows, then the port in the container"
         elif capture(port_re) | [.host, .container] | map(tonumber) | any(. < 1 or . > 65535) then "\($at).ports[\($i)]: a port is a number from 1 to 65535"
         else empty end ] end)
  + (if $m | has("env") | not then []
     elif $m.env | type != "object" then ["\($at).env must be an object, e.g. { \"NAME\": \"value\" }"]
     else [ $m.env | to_entries[] | select(.value | scalar | not) | "\($at).env\(key_path(.key)) must be a string, a number or true/false" ] end)
  + (if ($mods[$name].command | type) == "string" and ($mods[$name].command | split_args) == null
     then ["\($at).command: a quote has no pair; to pass quotes, write the command as a list"]
     elif $m | has("command") and ($m.command | type == "string" or (type == "array" and all(.[]; type == "string")) | not)
     then ["\($at).command must be a string or a list of strings"] else [] end)
  + (if $m | has("data") and ($m.data | type != "string" or (startswith("/") | not))
     then ["\($at).data must be a path in the container, e.g. \"/var/lib/mysql\""] else [] end)
  + (if $m | has("files") | not then []
     elif $m.files | type != "object" then ["\($at).files must be an object, e.g. { \"D:/Pictures\": \"/usr/share/nginx/html\" }"]
     else [ $m.files | to_entries[]
       | if .key == "" then "\($at).files: a source is empty"
         elif .value | type != "string" or (test("^/[^:]*(:(ro|rw))?\\z") | not) then "\($at).files\(key_path(.key)) must be a path in the container, e.g. \"/usr/share/nginx/html\", or with :rw at the end, writable"
         else empty end ] end)
  + (if $m | has("healthcheck") and ($m.healthcheck | type != "string" or length == 0)
     then ["\($at).healthcheck must be a shell command"] else [] end)
  + (if $m | has("needs") | not then []
     elif $m.needs | type != "array" then ["\($at).needs must be a list of modules, e.g. [\"mariadb\"]"]
     else [ $m.needs[]
       | if type != "string" then "\($at).needs: \(tojson) isn't a module name"
         elif . == $name then "\($at).needs itself"
         elif $mods[.] | type != "object" then "\($at).needs \(.), but there is no such module"
         elif $mods[.].enabled == false then "\($at).needs \(.), which is off"
         else empty end ] end)
  + (if $m | has("snippets") | not then []
     elif $m.snippets | type != "object" then ["\($at).snippets must be an object, e.g. { \"uri\": \"mysql://...\" }"]
     else [ $m.snippets | to_entries[] | select(.value | type == "string" or (type == "array" and all(.[]; type == "string")) | not)
       | "\($at).snippets\(key_path(.key)) must be a string or a list of lines" ] end)
  + (if $m | has("compose") | not then []
     elif $m.compose | type != "object" then ["\($at).compose must be an object of Docker Compose service fields"]
     else [ $m.compose | to_entries[] | select(.key == "command" or .key == "entrypoint")
       | select(.value | type == "string" and test("[;&|<>]"))
       | "\($at).compose.\(.key): Docker Compose cuts a string at ; & | < >, so write it as a list" ] end);

# Converts a "files" source to a WSL path: a Windows path maps to its drive under $mnt, a UNC path
# (\\wsl.localhost\...) to what wslpath made of it ($unc), and a relative path starts at the repo.
def source_path:
  if test("^(\\\\\\\\|//)") then ($unc[.] // .)
  elif test("^[A-Za-z]:([\\\\/]|\\z)") then $mnt + (.[0:1] | ascii_downcase) + "/" + (.[2:] | gsub("\\\\"; "/") | ltrimstr("/"))
  elif startswith("/") then .
  else $root + "/" + ltrimstr("./") end
  | gsub("/+"; "/") | if . == "/" then . else sub("/$"; "") end;

def service($name; $m; $binds):
  {image: $m.image, container_name: "wdt-\($name)", restart: "always", labels: {"wdt.module": $name}, logging: {driver: "local"}}
  + (if ($m.ports // []) == [] then {} else {ports: [$m.ports[] | "127.0.0.1:\(.)"]} end)
  + (if ($m.env // {}) == {} then {} else {environment: ($m.env | map_values(tostring))} end)
  + (if $m | has("command") then {command: $m.command} else {} end)
  + ([ (if $m.data then {type: "volume", source: "\($name)_data", target: $m.data} else empty end),
       ($binds[] | select(.module == $name) | {type: "bind", source: .path, target, read_only, bind: {create_host_path: false}}) ]
     | if length == 0 then {} else {volumes: .} end)
  + (if $m.healthcheck then {healthcheck: {test: ["CMD-SHELL", $m.healthcheck], interval: "30s", timeout: "10s", retries: 3, start_period: "5m", start_interval: "1s"}} else {} end)
  + (if ($m.needs // []) == [] then {} else {depends_on: $m.needs} end)
  # An image with compose.build is built when missing, never pulled; wdt update rebuilds it.
  + (if ($m.compose | type) == "object" and ($m.compose | has("build")) then {pull_policy: "never"} else {} end)
  # "compose" is merged over the result as by a Compose override file: objects merge recursively,
  # and volumes, ports, environment and labels extend the generated ones.
  | . as $gen | ($m.compose // {}) as $c
  | $gen * ($c | del(.volumes, .ports, .environment, .labels))
  # A value of the wrong type passes through unchanged for Compose to report.
  | if $c | has("volumes") then .volumes = (if ($c.volumes | type) == "array" then ($gen.volumes // []) + $c.volumes else $c.volumes end) else . end
  | if $c | has("ports") then .ports = (if ($c.ports | type) == "array" then ($gen.ports // []) + $c.ports else $c.ports end) else . end
  | if $c | has("environment") then .environment = ($c.environment | as_map | if type == "object" then ($gen.environment // {}) + . else . end) else . end
  | if $c | has("labels") then .labels = ($c.labels | as_map | if type == "object" then ($gen.labels // {}) + . else . end) else . end
  # Values are literal: $ is escaped as $$ so Compose interpolates nothing but ${WDT_WINDOWS}.
  | walk(if type == "string" then gsub("\\$"; "$$") | split(windows_mark) | join("${WDT_WINDOWS}") else . end);

if type != "object" then {errors: ["config.json must be an object, e.g. { \"modules\": { ... } }"]}
elif .modules | type != "object" then {errors: ["config.json needs \"modules\", e.g. { \"modules\": { \"redis\": { \"image\": \"redis:8-alpine\" } } }"]}
else
  .modules as $raw
  | check_top as $top
  | (.dashboard | if type == "object" then . else {} end) as $d
  # floor makes 7000.0 print as 7000.
  | {enabled: ($d.enabled != false), port: ($d.port | if type == "number" then floor else 7000 end)} as $dash
  | [$raw | to_entries[] | select(.key != "dashboard" and (.value | type) == "object" and .value.enabled != false) | .key] as $on
  # A string command is split before templates are filled: a value with spaces stays one argument.
  | [ $on[] | . as $name | $raw[$name]
      | if (.command | type) == "string" and (.command | split_args) != null then .command |= split_args else . end
      | fill_all($raw; $name; "modules" + key_path($name)) + {name: $name} ] as $filled
  | ($filled | map({key: .name, value}) | from_entries) as $mods
  | ([ $on[] as $name | $mods[$name].ports | if type == "array" then .[] else empty end
       | select(type == "string") | capture(port_re)? | {port: (.host | tonumber), proto: (.proto // "tcp"), service: $name} ]
     + (if $dash.enabled then [{port: $dash.port, proto: "tcp", service: "dashboard"}] else [] end)) as $ports
  | [ $ports | group_by([.port, .proto])[] | select(length > 1)
      | "port \(.[0].port)\(if .[0].proto == "udp" then "/udp" else "" end) is set for \(map(.service) | join(" and "))" ] as $clashes
  | ($top + [$filled[].errors[]] + [$on[] | check_module($raw; .; $mods[.])[]] + $clashes | dedupe) as $errors
  | if $errors != [] then {errors: $errors}
    else
      [ $on[] as $name | $mods[$name].files // {} | to_entries[]
        | (.value | capture("^(?<target>.+?)(:(?<mode>ro|rw))?$")) as $t
        | {module: $name, source: .key, path: (.key | source_path), target: $t.target, read_only: ($t.mode != "rw")} ] as $binds
      | {
          errors: [],
          binds: $binds,
          ports: $ports,
          compose: ({
            name: "wdt",
            services: ([$on[] | {key: ., value: service(.; $mods[.]; $binds)}] | from_entries),
            volumes: ([$on[] | select($mods[.].data) | {key: "\(.)_data", value: {}}] | from_entries),
            "x-wdt": {dashboard: $dash, windows: any($mods[] | del(.snippets) | .. | strings; contains(windows_mark))}
          } | if .volumes == {} then del(.volumes) else . end)
        }
    end
end
