# pkg DIR [LINE...]: gives DIR the Cargo.toml of a package named after the folder, as cargo new
# writes it, with the module's dependencies — axum, serde, serde_json and tokio — and a dependency
# LINE for each further argument, unless it has one
pkg() {
  [ -e "$1/Cargo.toml" ] && return
  dir=$1; shift
  mkdir -p "$dir/src" || return
  {
    printf '[package]\nname = "%s"\nversion = "0.1.0"\nedition = "2024"\n\n[dependencies]\n' "${dir##*/}"
    printf 'axum = "0.8.9"\nserde = { version = "1.0.229", features = ["derive"] }\nserde_json = "1.0.154"\ntokio = { version = "1.53.3", features = ["full"] }\n'
    for line in "$@"; do printf '%s\n' "$line"; done
  } > "$dir/Cargo.toml"
}

# start_bin PROGRAM PORT: starts PROGRAM, a server, in the background, with its output in
# /var/cache/sy-grade/server-PORT.log, and waits for it to listen on PORT; stop_bin stops it
start_bin() {
  bin=
  if ss -ltn "sport = :$2" | grep -q LISTEN; then
    echo "something already listens on port $2: stop the server you started there (Ctrl-C), then check again"
    return 1
  fi
  "$1" > "/var/cache/sy-grade/server-$2.log" 2>&1 &
  bin=$!
  tries=0
  until ss -ltn "sport = :$2" | grep -q LISTEN; do
    tries=$((tries + 1))
    if [ $tries -ge 100 ] || ! kill -0 "$bin" 2>/dev/null; then
      echo "the server didn't listen on port $2:"
      tail -n 3 "/var/cache/sy-grade/server-$2.log"
      return 1
    fi
    sleep 0.1
  done
}
stop_bin() {
  [ -n "$bin" ] || return 0
  kill "$bin" 2>/dev/null
  wait "$bin" 2>/dev/null
  bin=
}

# req METHOD PATH [BODY]: one request to the service on 127.0.0.1:3000, printing the body, given a
# newline of its own when it has none, and then the status on a line, so a check can assert both
req() {
  f=/var/cache/sy-grade/req.out
  if [ $# -ge 3 ]; then
    code=$(curl -sS -X "$1" -H 'content-type: application/json' -d "$3" -o "$f" -w '%{http_code}' "http://127.0.0.1:3000$2")
  else
    code=$(curl -sS -X "$1" -o "$f" -w '%{http_code}' "http://127.0.0.1:3000$2")
  fi
  if [ -s "$f" ]; then
    cat "$f"
    case $(tail -c 1 "$f") in "") ;; *) echo ;; esac
  fi
  echo "$code"
}
