# pkg DIR: gives DIR the Cargo.toml of a package named after the folder, as cargo new writes it,
# unless it has one
pkg() {
  [ -e "$1/Cargo.toml" ] && return
  mkdir -p "$1/src" && printf '[package]\nname = "%s"\nversion = "0.1.0"\nedition = "2024"\n\n[dependencies]\n' "${1##*/}" > "$1/Cargo.toml"
}
# macros DIR [DEPENDENCIES]: gives DIR the Cargo.toml of a proc-macro crate named after the folder,
# with DEPENDENCIES (lines such as `syn = "3"`) under [dependencies], unless it has one
macros() {
  [ -e "$1/Cargo.toml" ] && return
  mkdir -p "$1/src" && printf '[package]\nname = "%s"\nversion = "0.1.0"\nedition = "2024"\n\n[lib]\nproc-macro = true\n\n[dependencies]\n%s' "${1##*/}" "${2:+$2
}" > "$1/Cargo.toml"
}
