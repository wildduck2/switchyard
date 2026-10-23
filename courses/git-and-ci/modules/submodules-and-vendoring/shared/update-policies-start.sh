# A superproject whose two dependencies have both moved on since it last pinned them, and one of
# which carries a dependency of its own.
# SUBU_DIR is the learner's working folder. It holds yardlib.git and benchkit.git, two bare
# dependencies; tinylib.git, a dependency of benchkit; yard.git, a bare copy of the project to
# clone from; and book, the project itself with both dependencies pinned to commits that are no
# longer the tip.
# Nothing here goes near a network: every repository is a directory on the same machine, which is
# why the lesson's clones and updates carry `-c protocol.file.allow=always`.
# Every commit has a fixed date, identity and content, so every hash is the same for everybody.
# An existing working folder is left alone, so pressing the setup button twice cannot rebuild a
# repository under a solution.
set -eu
: "${SUBU_DIR:=/home/learner/lab/submodules-and-vendoring/policies}"
if [ -d "$SUBU_DIR" ]; then
  exit 0
fi

mkdir -p "$SUBU_DIR"
cd "$SUBU_DIR"

mkcommit() {
  printf '%s\n' "$2" >> "$1"
  git add "$1"
  GIT_AUTHOR_DATE="$3" GIT_COMMITTER_DATE="$3" git commit -q -m "$4"
}

ident() {
  git config set --local user.name 'Day Baker'
  git config set --local user.email day@yard.example
}

git init -q -b main tinylib
cd "$SUBU_DIR/tinylib"
ident
mkcommit tinylib.md 'A very small library.' '2026-09-15T09:00:00+00:00' 'tinylib: start the library'
cd "$SUBU_DIR"
git clone -q --bare tinylib tinylib.git
rm -rf tinylib

git init -q -b main yardlib
cd "$SUBU_DIR/yardlib"
ident
mkcommit yardlib.md 'Opening times for the yard.' '2026-09-16T09:00:00+00:00' 'yardlib: opening times'
mkcommit yardlib.md 'And the gate times too.'     '2026-09-17T09:00:00+00:00' 'yardlib: gate times'
cd "$SUBU_DIR"
git clone -q --bare yardlib yardlib.git
rm -rf yardlib

git init -q -b main benchkit
cd "$SUBU_DIR/benchkit"
ident
mkcommit benchkit.md 'How to measure a bench.' '2026-09-16T10:00:00+00:00' 'benchkit: measuring'
git -c protocol.file.allow=always submodule add -q ../tinylib.git vendor/tinylib
git add .
GIT_AUTHOR_DATE='2026-09-17T10:00:00+00:00' GIT_COMMITTER_DATE='2026-09-17T10:00:00+00:00' \
  git commit -q -m 'benchkit: vendor tinylib'
cd "$SUBU_DIR"
git clone -q --bare benchkit benchkit.git
rm -rf benchkit

git init -q --bare -b main yard.git

git init -q -b main book
cd "$SUBU_DIR/book"
ident
mkcommit README.md 'The yard book.' '2026-09-18T09:00:00+00:00' 'book: start the book'
git -c protocol.file.allow=always submodule add -q ../yardlib.git deps/yardlib
git -c protocol.file.allow=always submodule add -q ../benchkit.git deps/benchkit
git config set --file .gitmodules submodule.deps/yardlib.branch main
git -C deps/yardlib checkout -q HEAD~1
git add .
GIT_AUTHOR_DATE='2026-09-19T09:00:00+00:00' GIT_COMMITTER_DATE='2026-09-19T09:00:00+00:00' \
  git commit -q -m 'deps: pin yardlib and benchkit'
git remote add origin ../yard.git
git push -q origin main

# Both dependencies move on after the project pinned them, pushed by the other baker.
advance() {
  git clone -q "$SUBU_DIR/$1" "$SUBU_DIR/push"
  cd "$SUBU_DIR/push"
  git config set --local user.name 'Night Baker'
  git config set --local user.email night@yard.example
  mkcommit "$2" "$3" "$4" "$5"
  git push -q origin main
  cd "$SUBU_DIR"
  rm -rf "$SUBU_DIR/push"
}

advance yardlib.git  yardlib.md  'The side gate opens at six.' '2026-09-20T09:00:00+00:00' \
  'yardlib: the side gate'
advance benchkit.git benchkit.md 'And how to oil one.'         '2026-09-21T09:00:00+00:00' \
  'benchkit: oiling'

# The other baker's branch, which does nothing but move both pins to those new tips. main still
# holds the old pins, so a clone starts behind and the lesson can merge the move in when it wants.
cd "$SUBU_DIR/book"
git switch -q -c nightwork
git -C deps/yardlib fetch -q origin
git -C deps/benchkit fetch -q origin
git -C deps/yardlib checkout -q "$(git -C "$SUBU_DIR/yardlib.git" rev-parse main)"
git -C deps/benchkit checkout -q "$(git -C "$SUBU_DIR/benchkit.git" rev-parse main)"
GIT_AUTHOR_DATE='2026-09-22T09:00:00+00:00' GIT_COMMITTER_DATE='2026-09-22T09:00:00+00:00' \
  GIT_AUTHOR_NAME='Night Baker' GIT_AUTHOR_EMAIL=night@yard.example \
  GIT_COMMITTER_NAME='Night Baker' GIT_COMMITTER_EMAIL=night@yard.example \
  git commit -q -a -m 'deps: move yardlib and benchkit to the new tips'
git push -q origin nightwork
git switch -q main
git -c protocol.file.allow=always submodule update -q
