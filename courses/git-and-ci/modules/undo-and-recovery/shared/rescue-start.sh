# A repository with a short main line, a side branch of two commits, and a reflog that remembers how
# it got there. RESCUE_DIR is the folder that holds it, the repository is always RESCUE_DIR/yard, and
# RESCUE_SHAPE decides what has already gone wrong in it:
#   plain     nothing has gone wrong yet: main has three commits, gate has two more on top of the
#             second one, and both branches are where their commits are
#   cut       the gate branch has been deleted, so its two commits are still in the object store but
#             no name points at them and the branch's own reflog is gone with it
#   slipped   main has been reset two commits back by mistake, with the files thrown away
#   amended   the last commit on main was amended with a careless edit, so the delivery line that the
#             original commit added is no longer in the file or in the branch
#   dropped   gate was rebased onto main with its first commit left out, so one commit is missing
# The dates and the identity are fixed, so every commit has the same hash for everybody; the identity
# is --local, so a learner who has configured none still gets commits and their --global settings are
# untouched. An existing repository is left alone, so pressing the setup button twice cannot rebuild it
# under a solution.
set -eu
: "${RESCUE_DIR:=/home/learner/lab/undo-and-recovery/rescue}"
: "${RESCUE_SHAPE:=plain}"
if [ -d "$RESCUE_DIR/yard/.git" ]; then
  exit 0
fi
mkdir -p "$RESCUE_DIR"
cd "$RESCUE_DIR"
rm -rf yard
git init -q -b main yard
cd "$RESCUE_DIR/yard"
git config set --local user.name 'Hillside Bakery'
git config set --local user.email bakery@example.com

printf 'The yard opens at five.\n' > yard.md
git add yard.md
GIT_AUTHOR_DATE='2026-09-20T07:00:00+00:00' GIT_COMMITTER_DATE='2026-09-20T07:00:00+00:00' \
  git commit -q -m 'Start the yard book'

printf 'Deck oven: 40 minutes\n' > oven.md
git add oven.md
GIT_AUTHOR_DATE='2026-09-21T07:00:00+00:00' GIT_COMMITTER_DATE='2026-09-21T07:00:00+00:00' \
  git commit -q -m 'Add the oven list'

git switch -q -c gate
printf 'Gate code: 4821\n' > gate.md
git add gate.md
GIT_AUTHOR_DATE='2026-09-22T07:00:00+00:00' GIT_COMMITTER_DATE='2026-09-22T07:00:00+00:00' \
  git commit -q -m 'Add the gate code'

printf 'Bell: by the shutter\n' > bell.md
git add bell.md
GIT_AUTHOR_DATE='2026-09-23T07:00:00+00:00' GIT_COMMITTER_DATE='2026-09-23T07:00:00+00:00' \
  git commit -q -m 'Note the bell'

git switch -q main
printf 'The yard opens at five.\nDeliveries leave at six.\n' > yard.md
GIT_AUTHOR_DATE='2026-09-24T07:00:00+00:00' GIT_COMMITTER_DATE='2026-09-24T07:00:00+00:00' \
  git commit -q -a -m 'Add the delivery window'

if [ "$RESCUE_SHAPE" = cut ]; then
  # The tip it prints is the one the learner has to find again in the reflog, so it is not shown here.
  git branch -D gate > /dev/null
  exit 0
fi

if [ "$RESCUE_SHAPE" = slipped ]; then
  git reset -q --hard HEAD~2
  exit 0
fi

if [ "$RESCUE_SHAPE" = amended ]; then
  printf 'The yard opens at five.\nGate code: 4821\n' > yard.md
  GIT_AUTHOR_DATE='2026-09-24T07:00:00+00:00' GIT_COMMITTER_DATE='2026-09-25T07:00:00+00:00' \
    git commit -q --amend -a -m 'Add the delivery window and the gate code'
  exit 0
fi

if [ "$RESCUE_SHAPE" = dropped ]; then
  git switch -q gate
  GIT_COMMITTER_DATE='2026-09-26T07:00:00+00:00' \
    git rebase -q --onto main gate~1 gate > /dev/null 2>&1
  exit 0
fi
