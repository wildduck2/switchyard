# The yard book with a three-commit branch, at one of the stages this lesson walks through. REVERT_DIR
# chooses where it goes and REVERT_SHAPE how far it has got:
#   unmerged  main and oven-timer have both moved and nothing has been merged
#   merged    oven-timer has been merged into main, with the plain one-line message
#   reverted  the merge has also been reverted with git revert -m 1, so the branch's files are gone
#             from main while the merge commit is still in the history
# The branch touches timer.md and oven.md and main's own commit touches yard.md, so the merge never
# conflicts. An existing repository is left alone, so pressing the setup button twice cannot rebuild it
# under a solution. The dates and the identity are fixed, so every commit has the same hash for
# everybody; the identity is --local, so a learner who has configured none still gets commits and their
# --global settings are untouched.
set -eu
: "${REVERT_DIR:=/home/learner/lab/merge-engine/messages}"
: "${REVERT_SHAPE:=unmerged}"
if git -C "$REVERT_DIR" rev-parse --is-inside-work-tree >/dev/null 2>&1; then
  exit 0
fi
mkdir -p "$REVERT_DIR"
cd "$REVERT_DIR"
git init -b main -q
git config set --local user.name 'Hillside Bakery'
git config set --local user.email bakery@example.com

printf 'The yard opens at five.\n' > yard.md
git add yard.md
GIT_AUTHOR_DATE='2026-09-20T07:00:00+00:00' GIT_COMMITTER_DATE='2026-09-20T07:00:00+00:00' \
  git commit -q -m 'Start the yard book'

git switch -q -c oven-timer
printf 'Timer runs from the wall socket.\n' > timer.md
git add timer.md
GIT_AUTHOR_DATE='2026-09-21T07:00:00+00:00' GIT_COMMITTER_DATE='2026-09-21T07:00:00+00:00' \
  git commit -q -m 'Describe the timer'
printf 'Deck oven: 40 minutes\n' > oven.md
git add oven.md
GIT_AUTHOR_DATE='2026-09-21T08:00:00+00:00' GIT_COMMITTER_DATE='2026-09-21T08:00:00+00:00' \
  git commit -q -m 'Add the oven list'
printf 'Timer: 90 seconds a side\n' >> oven.md
GIT_AUTHOR_DATE='2026-09-21T09:00:00+00:00' GIT_COMMITTER_DATE='2026-09-21T09:00:00+00:00' \
  git commit -q -a -m 'Time the deck oven'

git switch -q main
printf 'Deliveries leave at six.\n' >> yard.md
GIT_AUTHOR_DATE='2026-09-22T07:00:00+00:00' GIT_COMMITTER_DATE='2026-09-22T07:00:00+00:00' \
  git commit -q -a -m 'Note the delivery window'

if [ "$REVERT_SHAPE" = unmerged ]; then
  exit 0
fi

GIT_AUTHOR_DATE='2026-09-23T07:00:00+00:00' GIT_COMMITTER_DATE='2026-09-23T07:00:00+00:00' \
  git merge -q --no-edit oven-timer

if [ "$REVERT_SHAPE" = reverted ]; then
  GIT_AUTHOR_DATE='2026-09-23T08:00:00+00:00' GIT_COMMITTER_DATE='2026-09-23T08:00:00+00:00' \
    git revert -m 1 --no-edit HEAD >/dev/null
fi
