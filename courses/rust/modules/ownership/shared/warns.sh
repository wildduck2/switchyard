# warns DIR: builds DIR without a network and prints its warnings as "file:line:column: warning:
# message", one per line, or "no warnings"; or why it could not build. The package's own build is
# removed first: a build that is up to date replays its warnings as they were first printed, which may
# not be in the short format
warns() {
  cd "$1" 2>/dev/null || { echo "There is no folder $1"; return 1; }
  [ -e Cargo.toml ] || { echo "There is no Cargo.toml in $1"; return 1; }
  cargo clean --offline -q -p "$(sed -n 's/^name *= *"\(.*\)"/\1/p' Cargo.toml | head -n 1)" 2>/dev/null
  out=$(cargo build --offline --message-format short 2>&1) || { echo "build failed: $(sy-build .)"; return 1; }
  w=$(printf '%s\n' "$out" | grep -E '^[^ ]+:[0-9]+:[0-9]+: warning')
  echo "${w:-no warnings}"
}
