# A repository with enough history that packing it has something to do.
# PACK_DIR is the learner's working folder. It holds book, a repository with forty commits over
# three files, one of which grows by a line in every commit so that the blobs are near-identical
# and delta compression has something to work with.
# A fourth file is written once and never touched again, and a branch is created, committed to and
# deleted, so the repository also contains one unreachable commit.
# PACK_STAGE decides how far the setup goes. base, the default, leaves every object loose, as it
# would be in a repository that has never been packed or cloned. packed runs git gc.
# Every commit has a fixed identity and date, and every branch switch is given a committer date of
# its own, so the object names and the reflog are the same for everybody.
# Nothing here goes near a network, and nothing outside the working folder is touched.
# An existing working folder is left alone, so pressing the setup button twice cannot rebuild a
# repository under a solution.
set -eu
: "${PACK_DIR:=/home/learner/lab/git-internals/pack}"
: "${PACK_STAGE:=base}"
if [ -d "$PACK_DIR" ]; then
  exit 0
fi

mkdir -p "$PACK_DIR"
cd "$PACK_DIR"

git init -q -b main book
cd "$PACK_DIR/book"
git config set --local user.name 'Day Baker'
git config set --local user.email day@yard.example

printf '%s\n' 'The yard book.' > README.md
printf '%s\n' 'Bread at six.' > bakery.md
git add README.md bakery.md
GIT_AUTHOR_DATE='2026-09-01T07:00:00+00:00' GIT_COMMITTER_DATE='2026-09-01T07:00:00+00:00' \
  git commit -q -m 'book: the opening page'

# One file that grows by a line a day: forty versions of nearly the same content.
c=1
while [ $c -le 39 ]; do
  printf 'day %03d: the gate was opened at five and locked at nine\n' "$c" >> hours.md
  git add hours.md
  day=$(printf '%02d' $(( (c % 28) + 1 )))
  month=$(printf '%02d' $(( (c / 28) + 9 )))
  GIT_AUTHOR_DATE="2026-$month-${day}T08:00:00+00:00" GIT_COMMITTER_DATE="2026-$month-${day}T08:00:00+00:00" \
    git commit -q -m "book: the gate on day $c"
  c=$((c + 1))
done

# A branch that is created, committed to and deleted: its commit is unreachable afterwards.
GIT_COMMITTER_DATE='2026-10-01T07:00:00+00:00' git switch -q -c mill
printf '%s\n' 'The mill grinds at seven.' > mill.md
git add mill.md
GIT_AUTHOR_DATE='2026-10-01T08:00:00+00:00' GIT_COMMITTER_DATE='2026-10-01T08:00:00+00:00' \
  git commit -q -m 'book: the mill'
GIT_COMMITTER_DATE='2026-10-01T09:00:00+00:00' git switch -q main
GIT_COMMITTER_DATE='2026-10-01T10:00:00+00:00' git branch -q -D mill

if [ "$PACK_STAGE" = "base" ]; then
  exit 0
fi

git gc -q
