# A small project with two dependencies, each a repository of its own.
# SUBM_DIR is the learner's working folder. It holds yardlib.git and benchkit.git, two bare
# repositories standing in for dependencies published somewhere; yard.git, a bare repository
# standing in for the project's own server; and book, the project itself, with both dependencies
# already added as submodules, committed and pushed.
# Every URL here is a relative path on this machine, so nothing goes near a network. Git refuses
# the file transport for submodules unless it is asked on the command line, which is why the
# commands below carry -c protocol.file.allow=always; the lesson meets that refusal on purpose.
# Every commit has a fixed date, identity and content, so every hash is the same for everybody.
# An existing working folder is left alone, so pressing the setup button twice cannot rebuild a
# repository under a solution.
set -eu
: "${SUBM_DIR:=/home/learner/lab/submodules-and-vendoring/layout}"
if [ -d "$SUBM_DIR" ]; then
  exit 0
fi

mkdir -p "$SUBM_DIR"
cd "$SUBM_DIR"

dep() {
  git init -q -b main "$1"
  cd "$SUBM_DIR/$1"
  git config set --local user.name 'Night Baker'
  git config set --local user.email night@yard.example
  printf '%s\n' "$2" > "$1.md"
  git add .
  GIT_AUTHOR_DATE='2026-09-18T07:00:00+00:00' GIT_COMMITTER_DATE='2026-09-18T07:00:00+00:00' \
    git commit -q -m "$1: first"
  printf '%s\n' "$3" >> "$1.md"
  git add .
  GIT_AUTHOR_DATE='2026-09-19T07:00:00+00:00' GIT_COMMITTER_DATE='2026-09-19T07:00:00+00:00' \
    git commit -q -m "$1: second"
  cd "$SUBM_DIR"
  git clone -q --bare "$1" "$1.git"
  rm -rf "$1"
}

dep yardlib  'Opening times for the yard.' 'And the gate times too.'
dep benchkit 'How to measure a bench.'     'And how to oil one.'

git init -q --bare -b main yard.git
git init -q -b main book
cd "$SUBM_DIR/book"
git config set --local user.name 'Day Baker'
git config set --local user.email day@yard.example

printf '%s\n' 'The yard opens at five.' > README.md
git add README.md
GIT_AUTHOR_DATE='2026-09-20T07:00:00+00:00' GIT_COMMITTER_DATE='2026-09-20T07:00:00+00:00' \
  git commit -q -m 'yard: start the book'

git remote add origin ../yard.git
git push -q -u origin main

git -c protocol.file.allow=always submodule add -q ../yardlib.git deps/yardlib
git -c protocol.file.allow=always submodule add -q ../benchkit.git deps/benchkit
GIT_AUTHOR_DATE='2026-09-21T07:00:00+00:00' GIT_COMMITTER_DATE='2026-09-21T07:00:00+00:00' \
  git commit -q -m 'deps: add yardlib and benchkit'
git push -q origin main
