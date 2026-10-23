# One repository with nothing signed in it yet, and no keys anywhere.
# SSHS_DIR is the learner's working folder. It holds book, a repository with three commits. The
# keys are made during the lesson, into a folder the lesson creates, so that they can be thrown
# away with the lab and never touch the account's own ssh keys.
# Every commit has a fixed date, identity and content, so every hash is the same for everybody.
# An existing working folder is left alone, so pressing the setup button twice cannot rebuild a
# repository under a solution.
set -eu
: "${SSHS_DIR:=/home/learner/lab/signing-and-releases/ssh}"
if [ -d "$SSHS_DIR" ]; then
  exit 0
fi

mkdir -p "$SSHS_DIR"
cd "$SSHS_DIR"

git init -q -b main book
cd "$SSHS_DIR/book"
git config set --local user.name 'Day Baker'
git config set --local user.email day@yard.example

n=0
say() {
  n=$((n + 1))
  printf '%s\n' "$2" >> "$1"
  git add "$1"
  GIT_AUTHOR_DATE="2026-09-$(printf '%02d' $((19 + n)))T07:00:00+00:00" \
  GIT_COMMITTER_DATE="2026-09-$(printf '%02d' $((19 + n)))T07:00:00+00:00" \
    git commit -q -m "$3"
}

say yard.md 'The yard opens at five.'       'yard: start the book'
say yard.md 'The gate is locked at nine.'   'yard: note the gate'
say oven.md 'The deck oven is lit at four.' 'oven: note the deck oven'
