# A repository that three accidents have already happened to.
# LOST_DIR is the learner's working folder. It holds book, a repository whose main branch once had
# four commits and now has two, a branch called mill that was created, committed to and deleted,
# and a stash that was pushed and then dropped.
# Nothing was removed from the object store: every lost commit is still there, unreachable, and
# every one of the three accidents left a trail in the reflog.
# Every commit, including the two Git writes for a stash, has a fixed identity and date, so the
# object names are the same for everybody.
# Nothing here goes near a network, and nothing outside the working folder is touched.
# An existing working folder is left alone, so pressing the setup button twice cannot rebuild a
# repository under a solution.
set -eu
: "${LOST_DIR:=/home/learner/lab/git-internals/lost}"
if [ -d "$LOST_DIR" ]; then
  exit 0
fi

mkdir -p "$LOST_DIR"
cd "$LOST_DIR"

git init -q -b main book
cd "$LOST_DIR/book"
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

# Two commits that a reset will throw away.
printf '%s\n' 'Bread at six.' 'Buns at eleven.' > bakery.md
git add bakery.md
GIT_AUTHOR_DATE='2026-09-03T07:00:00+00:00' GIT_COMMITTER_DATE='2026-09-03T07:00:00+00:00' \
  git commit -q -m 'book: buns as well'

printf '%s\n' 'The gate is locked at nine.' > gate.md
git add gate.md
GIT_AUTHOR_DATE='2026-09-04T07:00:00+00:00' GIT_COMMITTER_DATE='2026-09-04T07:00:00+00:00' \
  git commit -q -m 'book: the gate'

# Accident one: a branch created, committed to and deleted.
GIT_COMMITTER_DATE='2026-09-05T07:00:00+00:00' git switch -q -c mill
printf '%s\n' 'The mill grinds at seven.' > mill.md
git add mill.md
GIT_AUTHOR_DATE='2026-09-05T08:00:00+00:00' GIT_COMMITTER_DATE='2026-09-05T08:00:00+00:00' \
  git commit -q -m 'book: the mill'
GIT_COMMITTER_DATE='2026-09-05T09:00:00+00:00' git switch -q main
GIT_COMMITTER_DATE='2026-09-05T10:00:00+00:00' git branch -q -D mill

# Accident two: a stash that is pushed and then dropped.
printf '%s\n' 'The yard opens at five.' 'Half a rota, not finished.' > hours.md
GIT_AUTHOR_DATE='2026-09-06T07:00:00+00:00' GIT_COMMITTER_DATE='2026-09-06T07:00:00+00:00' \
  git stash push -q -m 'half the rota'
git stash drop -q

# Accident three: a reset that throws away the last two commits.
GIT_COMMITTER_DATE='2026-09-07T07:00:00+00:00' git reset -q --hard HEAD~2
