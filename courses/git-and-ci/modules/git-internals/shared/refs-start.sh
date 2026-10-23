# A repository with every kind of reference in it, and a reflog worth reading.
# REFS_DIR is the learner's working folder. It holds book, a repository with four commits on main,
# a second branch, a lightweight tag, an annotated tag, and a branch that was created, committed to
# and then deleted, so that its commit survives only in the reflog.
# REFS_STAGE decides how far the setup goes. base, the default, leaves every reference in its own
# file under .git/refs. packed runs git pack-refs --all, which moves them into .git/packed-refs.
# Every commit has a fixed identity and date, and every branch switch is given a committer date of
# its own, so the reflog entries are in order and read the same for everybody.
# Nothing here goes near a network, and nothing outside the working folder is touched.
# An existing working folder is left alone, so pressing the setup button twice cannot rebuild a
# repository under a solution.
set -eu
: "${REFS_DIR:=/home/learner/lab/git-internals/refs}"
: "${REFS_STAGE:=base}"
if [ -d "$REFS_DIR" ]; then
  exit 0
fi

mkdir -p "$REFS_DIR"
cd "$REFS_DIR"

git init -q -b main book
cd "$REFS_DIR/book"
git config set --local user.name 'Day Baker'
git config set --local user.email day@yard.example

printf '%s\n' 'The yard opens at five.' > hours.md
git add hours.md
GIT_AUTHOR_DATE='2026-09-01T07:00:00+00:00' GIT_COMMITTER_DATE='2026-09-01T07:00:00+00:00' \
  git commit -q -m 'book: the opening page'

printf '%s\n' 'Bread at six.' > bakery.md
git add bakery.md
GIT_AUTHOR_DATE='2026-09-02T07:00:00+00:00' GIT_COMMITTER_DATE='2026-09-02T07:00:00+00:00' \
  git commit -q -m 'book: the bakery'

git tag season-one
GIT_COMMITTER_DATE='2026-09-02T07:00:00+00:00' git tag -a v1 -m 'the first season'

# A branch of its own, left behind for the lesson to find.
GIT_COMMITTER_DATE='2026-09-02T08:00:00+00:00' git switch -q -c bakery
printf '%s\n' 'Bread at six.' 'Buns at eleven.' > bakery.md
git add bakery.md
GIT_AUTHOR_DATE='2026-09-03T07:00:00+00:00' GIT_COMMITTER_DATE='2026-09-03T07:00:00+00:00' \
  git commit -q -m 'book: buns as well'

# A branch that is created, committed to, and then deleted: the commit stays in the HEAD reflog.
GIT_COMMITTER_DATE='2026-09-03T08:00:00+00:00' git switch -q main
GIT_COMMITTER_DATE='2026-09-03T09:00:00+00:00' git switch -q -c mill
printf '%s\n' 'The mill grinds at seven.' > mill.md
git add mill.md
GIT_AUTHOR_DATE='2026-09-04T07:00:00+00:00' GIT_COMMITTER_DATE='2026-09-04T07:00:00+00:00' \
  git commit -q -m 'book: the mill'
GIT_COMMITTER_DATE='2026-09-04T08:00:00+00:00' git switch -q main
GIT_COMMITTER_DATE='2026-09-04T09:00:00+00:00' git branch -q -D mill

printf '%s\n' 'The yard opens at five.' 'The gate is locked at nine.' > hours.md
git add hours.md
GIT_AUTHOR_DATE='2026-09-05T07:00:00+00:00' GIT_COMMITTER_DATE='2026-09-05T07:00:00+00:00' \
  git commit -q -m 'book: the gate'

if [ "$REFS_STAGE" = "base" ]; then
  exit 0
fi

git pack-refs --all
