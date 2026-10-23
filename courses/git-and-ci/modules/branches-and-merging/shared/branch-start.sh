# A three-commit yard book to make branches out of. BRANCH_DIR chooses where it goes and BRANCH_SHAPE
# what is in it:
#   plain     one branch, main, and nothing else
#   branched  adds delivery-notes at the first commit and oven-timer, one commit ahead of main, which
#             changes oven.md and adds timer.md so the branch is not merged and the switch is not free
# An existing repository is left alone, so pressing the setup button twice cannot rebuild it under a
# solution. The dates and the identity are fixed, so every commit has the same hash for everybody; the
# identity is --local, so a learner who has configured none still gets commits and their --global
# settings are untouched.
set -eu
: "${BRANCH_DIR:=/home/learner/lab/branches-and-merging/branches}"
: "${BRANCH_SHAPE:=plain}"
if git -C "$BRANCH_DIR" rev-parse --is-inside-work-tree >/dev/null 2>&1; then
  exit 0
fi
mkdir -p "$BRANCH_DIR"
cd "$BRANCH_DIR"
git init -b main -q
git config set --local user.name 'Hillside Bakery'
git config set --local user.email bakery@example.com

printf 'The yard opens at five.\n' > yard.md
git add yard.md
GIT_AUTHOR_DATE='2026-09-20T07:00:00+00:00' GIT_COMMITTER_DATE='2026-09-20T07:00:00+00:00' \
  git commit -q -m 'Start the yard book'

printf 'Deck oven: 40 minutes\nRack oven: 25 minutes\n' > oven.md
git add oven.md
GIT_AUTHOR_DATE='2026-09-21T07:00:00+00:00' GIT_COMMITTER_DATE='2026-09-21T07:00:00+00:00' \
  git commit -q -m 'Add the oven list'

printf 'Deliveries leave at six.\n' >> yard.md
GIT_AUTHOR_DATE='2026-09-22T07:00:00+00:00' GIT_COMMITTER_DATE='2026-09-22T07:00:00+00:00' \
  git commit -q -a -m 'Note the delivery window'

if [ "$BRANCH_SHAPE" = branched ]; then
  git branch delivery-notes HEAD~2
  git switch -q -c oven-timer
  printf 'Timer runs from the wall socket.\n' > timer.md
  printf 'Timer: 90 seconds a side\n' >> oven.md
  git add timer.md
  GIT_AUTHOR_DATE='2026-09-23T07:00:00+00:00' GIT_COMMITTER_DATE='2026-09-23T07:00:00+00:00' \
    git commit -q -a -m 'Describe the timer'
  git switch -q main
fi
