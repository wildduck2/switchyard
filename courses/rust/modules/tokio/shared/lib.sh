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

# server: makes sure a mini-redis server answers on port 8080, starting mini-redis-server if nothing
# does and waiting for it; stop_server stops the one server started, and leaves any other running
server() {
  started=
  mini-redis-cli --port 8080 get probe >/dev/null 2>&1 && return 0
  mini-redis-server --port 8080 >/dev/null 2>&1 &
  started=$!
  tries=0
  until mini-redis-cli --port 8080 get probe >/dev/null 2>&1; do
    tries=$((tries + 1))
    if [ $tries -ge 100 ]; then
      echo "no mini-redis server answers on port 8080"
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
