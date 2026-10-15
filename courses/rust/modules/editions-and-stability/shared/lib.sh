# pkg DIR [EDITION]: gives DIR the Cargo.toml of a package named after the folder, with
# edition = EDITION, or with no edition key when there's no EDITION, unless it has one
pkg() {
  [ -e "$1/Cargo.toml" ] && return
  mkdir -p "$1/src"
  if [ -n "${2:-}" ]; then
    printf '[package]\nname = "%s"\nversion = "0.1.0"\nedition = "%s"\n\n[dependencies]\n' "${1##*/}" "$2" > "$1/Cargo.toml"
  else
    printf '[package]\nname = "%s"\nversion = "0.1.0"\n\n[dependencies]\n' "${1##*/}" > "$1/Cargo.toml"
  fi
}

# repo DIR MESSAGE: makes DIR a git repository with its own name and email, a .gitignore for
# target and a Cargo.lock, and commits all of it with MESSAGE, unless DIR is one already
repo() {
  [ -e "$1/.git" ] && return
  (
    cd "$1" || exit 1
    printf '/target\n' > .gitignore
    cargo generate-lockfile -q --offline
    git init -q -b main
    git config user.name learner
    git config user.email learner@lab.invalid
    git add -A
    git commit -q -m "$2"
  )
}
