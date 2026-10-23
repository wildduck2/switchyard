# The yard book with three branches off one root and a fourth history that shares nothing with it, so
# that every outcome of git merge-tree can be reached from one repository. PREVIEW_DIR chooses where it
# goes. The branches are:
#   main        added a Wednesday line to rota.md and rewrote sweep.md
#   night-rota  added a different Wednesday line and a different sweep.md, so a merge conflicts in both
#   oven-list   added oven.md and nothing else, so a merge is clean
#   recipes     an orphan branch with a root of its own, so a merge has no merge base at all
# No merge has been made and nothing is staged: the repository is left on main with a clean tree. An
# existing repository is left alone, so pressing the setup button twice cannot rebuild it under a
# solution. The dates and the identity are fixed, so every commit has the same hash for everybody; the
# identity is --local, so a learner who has configured none still gets commits and their --global
# settings are untouched.
set -eu
: "${PREVIEW_DIR:=/home/learner/lab/merge-engine/preview}"
if git -C "$PREVIEW_DIR" rev-parse --is-inside-work-tree >/dev/null 2>&1; then
  exit 0
fi
mkdir -p "$PREVIEW_DIR"
cd "$PREVIEW_DIR"
git init -b main -q
git config set --local user.name 'Hillside Bakery'
git config set --local user.email bakery@example.com

printf 'The yard opens at five.\n' > yard.md
printf 'Monday: Day Baker\nTuesday: Day Baker\n' > rota.md
printf 'Sweep at four.\n' > sweep.md
git add yard.md rota.md sweep.md
GIT_AUTHOR_DATE='2026-09-20T07:00:00+00:00' GIT_COMMITTER_DATE='2026-09-20T07:00:00+00:00' \
  git commit -q -m 'Start the yard book'

git switch -q -c night-rota
printf 'Wednesday: Night Baker\n' >> rota.md
printf 'Sweep at three.\n' > sweep.md
GIT_AUTHOR_DATE='2026-09-21T07:00:00+00:00' GIT_COMMITTER_DATE='2026-09-21T07:00:00+00:00' \
  git commit -q -a -m 'Put the night shift on Wednesday'

git switch -q -c oven-list main
printf 'Deck oven: 40 minutes\nRack oven: 25 minutes\n' > oven.md
git add oven.md
GIT_AUTHOR_DATE='2026-09-21T08:00:00+00:00' GIT_COMMITTER_DATE='2026-09-21T08:00:00+00:00' \
  git commit -q -m 'Add the oven list'

git switch -q --orphan recipes
rm -f yard.md rota.md sweep.md oven.md
printf 'Rye: 14 hours\n' > rye.md
git add rye.md
GIT_AUTHOR_DATE='2026-09-21T09:00:00+00:00' GIT_COMMITTER_DATE='2026-09-21T09:00:00+00:00' \
  git commit -q -m 'Add the rye sheet'

git switch -q main
printf 'Wednesday: Day Baker\n' >> rota.md
printf 'Sweep at four and at nine.\n' > sweep.md
GIT_AUTHOR_DATE='2026-09-22T07:00:00+00:00' GIT_COMMITTER_DATE='2026-09-22T07:00:00+00:00' \
  git commit -q -a -m 'Put the day shift on Wednesday'
