# A project and one dependency, laid out for copying code in by hand.
# VEND_DIR is the learner's working folder. It holds yardlib.git, a bare dependency with a little
# history, and book, the project that will vendor it.
# Nothing here goes near a network: both repositories are directories on the same machine.
# Every commit has a fixed date, identity and content, so every hash is the same for everybody.
# An existing working folder is left alone, so pressing the setup button twice cannot rebuild a
# repository under a solution.
set -eu
: "${VEND_DIR:=/home/learner/lab/submodules-and-vendoring/vendored}"
if [ -d "$VEND_DIR" ]; then
  exit 0
fi

mkdir -p "$VEND_DIR"
cd "$VEND_DIR"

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
cd "$VEND_DIR/yardlib"
ident
mkcommit yardlib.md 'Opening times for the yard.' '2026-09-15T09:00:00+00:00' 'yardlib: opening times'
mkcommit yardlib.md 'The gate is locked at nine.' '2026-09-16T09:00:00+00:00' 'yardlib: gate times'
cd "$VEND_DIR"
git clone -q --bare yardlib yardlib.git
rm -rf yardlib

git init -q -b main book
cd "$VEND_DIR/book"
ident
mkcommit README.md 'The yard book.'          '2026-09-18T09:00:00+00:00' 'book: start the book'
mkcommit README.md 'It is kept in one repo.' '2026-09-19T09:00:00+00:00' 'book: one repository'
