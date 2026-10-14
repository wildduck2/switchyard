# lib DIR: gives DIR the Cargo.toml of a library package named after the folder, unless it has
# one, so an exercise's src/lib.rs builds and its tests can call its functions
lib() {
  [ -e "$1/Cargo.toml" ] && return
  mkdir -p "$1/src" && printf '[package]\nname = "%s"\nversion = "0.1.0"\nedition = "2024"\n\n[dependencies]\n' "${1##*/}" > "$1/Cargo.toml"
}
