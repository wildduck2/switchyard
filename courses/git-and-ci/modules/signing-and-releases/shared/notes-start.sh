# One repository with a short history and a branch, and no notes anywhere.
# NOTES_DIR is the learner's working folder. It holds book, a repository with four commits on main
# and a side branch of one commit taken from the second of them.
# Nothing is annotated yet: refs/notes does not exist until the lesson creates it.
# Every commit has a fixed date, identity and content, so every hash is the same for everybody.
# An existing working folder is left alone, so pressing the setup button twice cannot rebuild a
# repository under a solution.
set -eu
: "${NOTES_DIR:=/home/learner/lab/signing-and-releases/notes}"
if [ -d "$NOTES_DIR" ]; then
  exit 0
fi

mkdir -p "$NOTES_DIR"
cd "$NOTES_DIR"

git init -q -b main book
cd "$NOTES_DIR/book"
git config set --local user.name 'Day Baker'
git config set --local user.email day@yard.example

say() {
  printf '%s\n' "$3" >> "$2"
  git add "$2"
  GIT_AUTHOR_DATE="2026-09-$1T07:00:00+00:00" GIT_COMMITTER_DATE="2026-09-$1T07:00:00+00:00" \
    git commit -q -m "$4"
}

say 20 yard.md 'The yard opens at five.'       'yard: start the book'
say 21 yard.md 'The gate is locked at nine.'   'yard: note the gate'
say 22 oven.md 'The deck oven is lit at four.' 'oven: note the deck oven'
say 23 jam.md  'The jam stall opens at six.'   'stall: add the jam stall'

git switch -q -c side main~2
say 24 bench.md 'The long bench seats twelve.' 'bench: add the long bench'
git switch -q main
