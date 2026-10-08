# INI files that WSL reads: /etc/wsl.conf and %UserProfile%\.wslconfig.

# Prints an INI file as UTF-8 with LF line endings. WSL also accepts a UTF-8 BOM and UTF-16, which
# PowerShell's > writes.
ini_text() {
  [[ -f $1 ]] || return 0
  if [[ $(head -c 2 -- "$1" | od -An -tx1 | tr -d ' \n') == fffe ]]; then
    iconv -f UTF-16 -t UTF-8 -- "$1"
  else
    cat -- "$1"
  fi | sed -e '1s/^\xEF\xBB\xBF//' -e 's/\r$//'
}

# Prints a key's value in a [section]. As in WSL, a # comment after a header or value is ignored.
ini_get() {
  ini_text "$1" | awk -v section="$2" -v key="$3" '
    /^[[:space:]]*\[/ { s = tolower($0); sub(/\].*$/, "", s); gsub(/[[[:space:]]/, "", s); inside = (s == tolower(section)); next }
    inside && index($0, "=") {
      k = substr($0, 1, index($0, "=") - 1); gsub(/[[:space:]]/, "", k)
      if (tolower(k) == tolower(key)) {
        v = substr($0, index($0, "=") + 1); sub(/[[:space:]]+#.*$/, "", v)
        gsub(/^[[:space:]]+|[[:space:]]+$/, "", v); gsub(/^"|"$/, "", v)
        print v; exit
      }
    }'
}

# Prints the file with key=value set in [section], keeping everything else, CRLF line endings
# included. A file with a BOM or in UTF-16 is printed as UTF-8 with a BOM.
ini_set() {
  local bom='' crlf=''
  if [[ -f $1 ]]; then
    [[ $(head -c 3 -- "$1" | od -An -tx1 | tr -d ' \n') == @(efbbbf|fffe*) ]] && bom=$'\xEF\xBB\xBF'
    grep -q $'\r' -- "$1" && crlf=$'\r'
  fi
  printf '%s' "$bom"
  ini_text "$1" | awk -v section="$2" -v key="$3" -v value="$4" '
    function flush() { while (blank > 0) { print ""; blank-- } }
    /^[[:space:]]*$/ { blank++; next }
    /^[[:space:]]*\[/ {
      if (inside && !done) { print key "=" value; done = 1 }
      flush()
      s = tolower($0); sub(/\].*$/, "", s); gsub(/[[[:space:]]/, "", s); inside = (s == tolower(section))
      print; next
    }
    {
      flush()
      if (inside && index($0, "=")) {
        k = substr($0, 1, index($0, "=") - 1); gsub(/[[:space:]]/, "", k)
        if (tolower(k) == tolower(key)) { if (!done) print key "=" value; done = 1; next }
      }
      print
    }
    END {
      if (!done) {
        if (!inside) { if (NR) print ""; print "[" section "]" }
        print key "=" value
      }
    }' | sed "s/\$/$crlf/"
}
