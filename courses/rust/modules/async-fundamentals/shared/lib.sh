# pkg DIR: gives DIR the Cargo.toml of a package named after the folder, as cargo new writes it,
# with the module's two dependencies, futures and tokio, unless it has one
pkg() {
  [ -e "$1/Cargo.toml" ] && return
  mkdir -p "$1/src" && printf '[package]\nname = "%s"\nversion = "0.1.0"\nedition = "2024"\n\n[dependencies]\nfutures = "0.3.34"\ntokio = { version = "1.53.3", features = ["rt-multi-thread", "time", "sync", "fs"] }\n' "${1##*/}" > "$1/Cargo.toml"
}
