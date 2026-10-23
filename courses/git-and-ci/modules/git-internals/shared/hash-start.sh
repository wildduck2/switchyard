# The same two files in two repositories that disagree about which hash function to use.
# HASH_DIR is the learner's working folder. It holds book, an ordinary SHA-1 repository with one
# commit over two small files whose sizes are easy to check by hand.
# HASH_STAGE decides how far the setup goes. base, the default, creates book alone. both also
# creates yard256, a repository built with --object-format=sha256 holding exactly the same two
# files and the same commit message, so that every name in it can be compared with its SHA-1
# counterpart.
# Every commit has a fixed identity and date, so the object names are the same for everybody.
# Nothing here goes near a network, and nothing outside the working folder is touched.
# An existing working folder is left alone, so pressing the setup button twice cannot rebuild a
# repository under a solution.
set -eu
: "${HASH_DIR:=/home/learner/lab/git-internals/hash}"
: "${HASH_STAGE:=base}"
if [ -d "$HASH_DIR" ]; then
  exit 0
fi

mkdir -p "$HASH_DIR"
cd "$HASH_DIR"

git init -q -b main book
cd "$HASH_DIR/book"
git config set --local user.name 'Day Baker'
git config set --local user.email day@yard.example
printf '%s\n' 'The yard opens at five.' > hours.md
printf '%s\n' 'Bread at six.' > bakery.md
git add hours.md bakery.md
GIT_AUTHOR_DATE='2026-09-01T07:00:00+00:00' GIT_COMMITTER_DATE='2026-09-01T07:00:00+00:00' \
  git commit -q -m 'book: the opening page'

if [ "$HASH_STAGE" = "base" ]; then
  exit 0
fi

cd "$HASH_DIR"
git init -q -b main --object-format=sha256 yard256
cd "$HASH_DIR/yard256"
git config set --local user.name 'Day Baker'
git config set --local user.email day@yard.example
printf '%s\n' 'The yard opens at five.' > hours.md
printf '%s\n' 'Bread at six.' > bakery.md
git add hours.md bakery.md
GIT_AUTHOR_DATE='2026-09-01T07:00:00+00:00' GIT_COMMITTER_DATE='2026-09-01T07:00:00+00:00' \
  git commit -q -m 'book: the opening page'
