# pkg DIR [LINE...]: gives DIR the Cargo.toml of a package named after the folder, as cargo new writes it,
# with the module's dependencies, tokio and mini-redis, and a dependency LINE for each further argument,
# unless it has one
pkg() {
  [ -e "$1/Cargo.toml" ] && return
  dir=$1; shift
  mkdir -p "$dir/src" || return
  {
    printf '[package]\nname = "%s"\nversion = "0.1.0"\nedition = "2024"\n\n[dependencies]\n' "${dir##*/}"
    printf 'mini-redis = "0.4.1"\ntokio = { version = "1.53.3", features = ["full"] }\n'
    for line in "$@"; do printf '%s\n' "$line"; done
  } > "$dir/Cargo.toml"
}

# server [PORT]: makes sure a mini-redis server answers on PORT, 8080 by default, starting
# mini-redis-server if nothing does and waiting for it; stop_server stops the one server started,
# and leaves any other running
server() {
  started=
  port=${1:-8080}
  mini-redis-cli --port "$port" get probe >/dev/null 2>&1 && return 0
  mini-redis-server --port "$port" >/dev/null 2>&1 &
  started=$!
  tries=0
  until mini-redis-cli --port "$port" get probe >/dev/null 2>&1; do
    tries=$((tries + 1))
    if [ $tries -ge 100 ]; then
      echo "no mini-redis server answers on port $port"
      return 1
    fi
    sleep 0.1
  done
}
stop_server() {
  [ -n "$started" ] || return 0
  kill "$started" 2>/dev/null
  wait "$started" 2>/dev/null
  started=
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
