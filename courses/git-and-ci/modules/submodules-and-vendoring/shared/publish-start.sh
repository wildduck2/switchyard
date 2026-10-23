# A project and its one dependency, each with a server of its own, and two people with a clone of
# both.
# SUBP_DIR is the learner's working folder. It holds yardlib.git, the dependency's server;
# yard.git, the project's server; book, Day Baker's clone with the dependency checked out; and
# desk, Night Baker's clone of the same thing.
# Nothing here goes near a network: every repository is a directory on the same machine, which is
# why the lesson's pushes and updates carry `-c protocol.file.allow=always`.
# Both clones, and the dependency checkout inside each of them, already have an identity
# configured, so the lesson can get on with pushing.
# Every commit has a fixed date, identity and content, so every hash is the same for everybody.
# An existing working folder is left alone, so pressing the setup button twice cannot rebuild a
# repository under a solution.
set -eu
: "${SUBP_DIR:=/home/learner/lab/submodules-and-vendoring/publishing}"
if [ -d "$SUBP_DIR" ]; then
  exit 0
fi

mkdir -p "$SUBP_DIR"
cd "$SUBP_DIR"

ident() {
  git config set --local user.name "$1"
  git config set --local user.email "$2"
}

git init -q -b main yardlib
cd "$SUBP_DIR/yardlib"
ident 'Day Baker' day@yard.example
printf '%s\n' 'Opening times for the yard.' > yardlib.md
git add yardlib.md
GIT_AUTHOR_DATE='2026-09-16T09:00:00+00:00' GIT_COMMITTER_DATE='2026-09-16T09:00:00+00:00' \
  git commit -q -m 'yardlib: opening times'
printf '%s\n' 'The gate is locked at nine.' >> yardlib.md
git add yardlib.md
GIT_AUTHOR_DATE='2026-09-17T09:00:00+00:00' GIT_COMMITTER_DATE='2026-09-17T09:00:00+00:00' \
  git commit -q -m 'yardlib: gate times'
cd "$SUBP_DIR"
git clone -q --bare yardlib yardlib.git
rm -rf yardlib

git init -q --bare -b main yard.git

git init -q -b main build
cd "$SUBP_DIR/build"
ident 'Day Baker' day@yard.example
printf '%s\n' 'The yard book.' > README.md
git add README.md
GIT_AUTHOR_DATE='2026-09-18T09:00:00+00:00' GIT_COMMITTER_DATE='2026-09-18T09:00:00+00:00' \
  git commit -q -m 'book: start the book'
git -c protocol.file.allow=always submodule add -q ../yardlib.git deps/yardlib
git add .
GIT_AUTHOR_DATE='2026-09-19T09:00:00+00:00' GIT_COMMITTER_DATE='2026-09-19T09:00:00+00:00' \
  git commit -q -m 'deps: pin yardlib'
git remote add origin ../yard.git
git push -q origin main
cd "$SUBP_DIR"
rm -rf build

clone_for() {
  git -c protocol.file.allow=always clone -q --recurse-submodules yard.git "$1"
  cd "$SUBP_DIR/$1"
  ident "$2" "$3"
  cd "$SUBP_DIR/$1/deps/yardlib"
  ident "$2" "$3"
  git switch -q main
  cd "$SUBP_DIR"
}

clone_for book 'Day Baker'   day@yard.example
clone_for desk 'Night Baker' night@yard.example
