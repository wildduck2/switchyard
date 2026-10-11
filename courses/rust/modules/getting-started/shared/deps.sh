# deps DIR: prints the dependencies DIR/Cargo.toml asks for, one per line and sorted, as
# "<table> <name> <requirement> [<features>]", where table is normal, dev or build; or says why
# it cannot
deps() {
  [ -e "$1/Cargo.toml" ] || { echo "There is no Cargo.toml in $1"; return 1; }
  m=$(cd "$1" && RUSTUP_AUTO_INSTALL=0 cargo metadata --offline --no-deps --format-version 1 2>&1) ||
    { echo "$m" | grep -m 1 '^error'; return 1; }
  echo "$m" | jq -r '.packages[0].dependencies[] | "\(.kind // "normal") \(.name) \(.req) [\(.features | join(","))]"' | sort
}
