# A project with two dependencies, one of which has a dependency of its own, ready to be moved,
# removed and put back.
# SUBMV_DIR is the learner's working folder. It holds tinylib.git, yardlib.git and benchkit.git,
# three bare dependencies; yard.git, the project's server; store, an empty directory standing in
# for somewhere else the dependency servers could live; and book, a clone of the project with
# everything checked out.
# Nothing here goes near a network: every repository is a directory on the same machine, which is
# why the lesson's clones and updates carry `-c protocol.file.allow=always`.
# Every commit has a fixed date, identity and content, so every hash is the same for everybody.
# An existing working folder is left alone, so pressing the setup button twice cannot rebuild a
# repository under a solution.
set -eu
: "${SUBMV_DIR:=/home/learner/lab/submodules-and-vendoring/moving}"
if [ -d "$SUBMV_DIR" ]; then
  exit 0
fi

mkdir -p "$SUBMV_DIR/store"
cd "$SUBMV_DIR"

ident() {
  git config set --local user.name 'Day Baker'
  git config set --local user.email day@yard.example
}

git init -q -b main tinylib
cd "$SUBMV_DIR/tinylib"
ident
printf '%s\n' 'A very small library.' > tinylib.md
git add tinylib.md
GIT_AUTHOR_DATE='2026-09-15T09:00:00+00:00' GIT_COMMITTER_DATE='2026-09-15T09:00:00+00:00' \
  git commit -q -m 'tinylib: start the library'
cd "$SUBMV_DIR"
git clone -q --bare tinylib tinylib.git
rm -rf tinylib

git init -q -b main yardlib
cd "$SUBMV_DIR/yardlib"
ident
printf '%s\n' 'Opening times for the yard.' > yardlib.md
git add yardlib.md
GIT_AUTHOR_DATE='2026-09-16T09:00:00+00:00' GIT_COMMITTER_DATE='2026-09-16T09:00:00+00:00' \
  git commit -q -m 'yardlib: opening times'
cd "$SUBMV_DIR"
git clone -q --bare yardlib yardlib.git
rm -rf yardlib

git init -q -b main benchkit
cd "$SUBMV_DIR/benchkit"
ident
printf '%s\n' 'How to measure a bench.' > benchkit.md
git add benchkit.md
GIT_AUTHOR_DATE='2026-09-16T10:00:00+00:00' GIT_COMMITTER_DATE='2026-09-16T10:00:00+00:00' \
  git commit -q -m 'benchkit: measuring'
git -c protocol.file.allow=always submodule add -q ../tinylib.git vendor/tinylib
git add .
GIT_AUTHOR_DATE='2026-09-17T10:00:00+00:00' GIT_COMMITTER_DATE='2026-09-17T10:00:00+00:00' \
  git commit -q -m 'benchkit: vendor tinylib'
cd "$SUBMV_DIR"
git clone -q --bare benchkit benchkit.git
rm -rf benchkit

git init -q --bare -b main yard.git

git init -q -b main build
cd "$SUBMV_DIR/build"
ident
printf '%s\n' 'The yard book.' > README.md
git add README.md
GIT_AUTHOR_DATE='2026-09-18T09:00:00+00:00' GIT_COMMITTER_DATE='2026-09-18T09:00:00+00:00' \
  git commit -q -m 'book: start the book'
git -c protocol.file.allow=always submodule add -q ../yardlib.git deps/yardlib
git -c protocol.file.allow=always submodule add -q ../benchkit.git deps/benchkit
git add .
GIT_AUTHOR_DATE='2026-09-19T09:00:00+00:00' GIT_COMMITTER_DATE='2026-09-19T09:00:00+00:00' \
  git commit -q -m 'deps: pin yardlib and benchkit'
git remote add origin ../yard.git
git push -q origin main
cd "$SUBMV_DIR"
rm -rf build

git -c protocol.file.allow=always clone -q --recurse-submodules yard.git book
cd "$SUBMV_DIR/book"
ident
