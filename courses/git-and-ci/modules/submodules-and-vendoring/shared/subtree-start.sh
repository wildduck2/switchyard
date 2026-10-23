# A project and two dependencies, laid out for importing code rather than pointing at it.
# SUBT_DIR is the learner's working folder. It holds yardlib.git and benchkit.git, two bare
# dependencies with a little history each, and book, the project that will import them.
# Nothing here goes near a network: every repository is a directory on the same machine. Subtrees
# need no protocol exception, because nothing is cloned behind the project's back.
# Every commit has a fixed date, identity and content, so every hash is the same for everybody.
# An existing working folder is left alone, so pressing the setup button twice cannot rebuild a
# repository under a solution.
set -eu
: "${SUBT_DIR:=/home/learner/lab/submodules-and-vendoring/subtrees}"
if [ -d "$SUBT_DIR" ]; then
  exit 0
fi

mkdir -p "$SUBT_DIR"
cd "$SUBT_DIR"

ident() {
  git config set --local user.name 'Day Baker'
  git config set --local user.email day@yard.example
}

mkcommit() {
  printf '%s\n' "$2" >> "$1"
  git add "$1"
  GIT_AUTHOR_DATE="$3" GIT_COMMITTER_DATE="$3" git commit -q -m "$4"
}

git init -q -b main yardlib
cd "$SUBT_DIR/yardlib"
ident
mkcommit yardlib.md 'Opening times for the yard.' '2026-09-15T09:00:00+00:00' 'yardlib: opening times'
mkcommit yardlib.md 'The gate is locked at nine.' '2026-09-16T09:00:00+00:00' 'yardlib: gate times'
cd "$SUBT_DIR"
git clone -q --bare yardlib yardlib.git
rm -rf yardlib

git init -q -b main benchkit
cd "$SUBT_DIR/benchkit"
ident
mkcommit benchkit.md 'How to measure a bench.' '2026-09-15T10:00:00+00:00' 'benchkit: measuring'
mkcommit benchkit.md 'And how to oil one.'     '2026-09-16T10:00:00+00:00' 'benchkit: oiling'
cd "$SUBT_DIR"
git clone -q --bare benchkit benchkit.git
rm -rf benchkit

git init -q -b main book
cd "$SUBT_DIR/book"
ident
mkcommit README.md 'The yard book.'          '2026-09-18T09:00:00+00:00' 'book: start the book'
mkcommit README.md 'It is kept in one repo.' '2026-09-19T09:00:00+00:00' 'book: one repository'
