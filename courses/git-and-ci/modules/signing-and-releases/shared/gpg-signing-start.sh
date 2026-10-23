# One repository with nothing signed in it yet, and an empty place for a throwaway key to live.
# GPGD_DIR is the learner's working folder. It holds book, a repository with three commits, and
# nothing else: the key is made during the lesson, into a keyring folder the lesson creates.
# The keyring is kept inside the lab rather than in the account's own, so that it can be thrown
# away with the folder and cannot touch anything else on the machine.
# Every commit has a fixed date, identity and content, so every hash is the same for everybody.
# An existing working folder is left alone, so pressing the setup button twice cannot rebuild a
# repository under a solution.
set -eu
: "${GPGD_DIR:=/home/learner/lab/signing-and-releases/gpg}"
if [ -d "$GPGD_DIR" ]; then
  exit 0
fi

mkdir -p "$GPGD_DIR"
cd "$GPGD_DIR"

git init -q -b main book
cd "$GPGD_DIR/book"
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

say yard.md 'The yard opens at five.'      'yard: start the book'
say yard.md 'The gate is locked at nine.'  'yard: note the gate'
say oven.md 'The deck oven is lit at four.' 'oven: note the deck oven'
