# A topic branch whose commits conflict with main, so every replay of it stops. SEQ_DIR is the folder that
# holds the repository and SEQ_SHAPE decides what state it is left in:
#   plain    nothing in progress; the branch is checked out and the tree is clean
#   stopped  git rebase main has been run and has stopped on the first conflict
#   halfway  a cherry-pick of three commits onto main landed one, conflicted on the second and was then
#            abandoned with git cherry-pick --quit, so main is one commit ahead with a conflicted file
# An existing repository is left alone, so pressing the setup button twice cannot rebuild it under a
# solution. The dates and the identity are fixed, so every commit has the same hash for everybody; the
# identity is --local, so a learner who has configured none still gets commits and their --global settings
# are untouched.
set -eu
: "${SEQ_DIR:=/home/learner/lab/rewriting-history/sequencer}"
: "${SEQ_SHAPE:=plain}"
if git -C "$SEQ_DIR" rev-parse --is-inside-work-tree >/dev/null 2>&1; then
  exit 0
fi
mkdir -p "$SEQ_DIR"
cd "$SEQ_DIR"
git init -b main -q
git config set --local user.name 'Hillside Bakery'
git config set --local user.email bakery@example.com

printf 'Monday: Day Baker\nTuesday: Day Baker\n' > rota.md
git add rota.md
GIT_AUTHOR_DATE='2026-09-20T07:00:00+00:00' GIT_COMMITTER_DATE='2026-09-20T07:00:00+00:00' \
  git commit -q -m 'Post the rota'

git switch -q -c topic
printf 'Wednesday: Night Baker\n' >> rota.md
GIT_AUTHOR_DATE='2026-09-21T07:00:00+00:00' GIT_COMMITTER_DATE='2026-09-21T07:00:00+00:00' \
  git commit -q -a -m 'Put the night shift on Wednesday'
printf 'Night loaves: 20\n' > night.md
git add night.md
GIT_AUTHOR_DATE='2026-09-22T07:00:00+00:00' GIT_COMMITTER_DATE='2026-09-22T07:00:00+00:00' \
  git commit -q -m 'Add the night loaves list'
printf 'Thursday: Night Baker\n' >> rota.md
GIT_AUTHOR_DATE='2026-09-23T07:00:00+00:00' GIT_COMMITTER_DATE='2026-09-23T07:00:00+00:00' \
  git commit -q -a -m 'Put the night shift on Thursday'

git switch -q main
printf 'Wednesday: Day Baker\nThursday: Day Baker\n' >> rota.md
GIT_AUTHOR_DATE='2026-09-24T07:00:00+00:00' GIT_COMMITTER_DATE='2026-09-24T07:00:00+00:00' \
  git commit -q -a -m 'Fill in the rest of the week'
git switch -q topic

if [ "$SEQ_SHAPE" = stopped ]; then
  git rebase main >/dev/null 2>&1 || true
fi

if [ "$SEQ_SHAPE" = halfway ]; then
  git switch -q main
  # The committer date is pinned so that the commit this lands has the same hash for everybody.
  GIT_AUTHOR_DATE='2026-09-25T07:00:00+00:00' GIT_COMMITTER_DATE='2026-09-25T07:00:00+00:00' \
    git cherry-pick topic~1 topic~2 topic >/dev/null 2>&1 || true
  git cherry-pick --quit >/dev/null 2>&1 || true
fi
