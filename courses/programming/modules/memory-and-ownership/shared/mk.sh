# mk DIR: makes the binary package DIR, a folder under /home/learner/lab named after the package, with
# standard input as its src/main.rs; a package that is already there is kept as it is
mk() {
  if [ -e "$1/Cargo.toml" ]; then cat >/dev/null; return; fi
  mkdir -p "${1%/*}" && (cd "${1%/*}" && cargo new -q "${1##*/}") && cat > "$1/src/main.rs"
}
