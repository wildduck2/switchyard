# The yard book with a side branch to merge. MERGE_DIR chooses where it goes and MERGE_SHAPE the shape
# of the history:
#   ahead     main has three commits and oven-timer has two more on top of them, so a merge can fast-forward
#   diverged  main also has a commit of its own, so the two branches have both moved and a merge has to
#             make a commit
# The branch touches timer.md and oven.md and main's own commit touches rota.md, so a merge of the two
# never conflicts. An existing repository is left alone, so pressing the setup button twice cannot rebuild
# it under a solution. The dates and the identity are fixed, so every commit has the same hash for
# everybody; the identity is --local, so a learner who has configured none still gets commits and their
# --global settings are untouched.
set -eu
: "${MERGE_DIR:=/home/learner/lab/branches-and-merging/merge}"
: "${MERGE_SHAPE:=ahead}"
if git -C "$MERGE_DIR" rev-parse --is-inside-work-tree >/dev/null 2>&1; then
  exit 0
fi
mkdir -p "$MERGE_DIR"
cd "$MERGE_DIR"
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

git switch -q -c oven-timer
printf 'Timer runs from the wall socket.\n' > timer.md
git add timer.md
GIT_AUTHOR_DATE='2026-09-23T07:00:00+00:00' GIT_COMMITTER_DATE='2026-09-23T07:00:00+00:00' \
  git commit -q -m 'Describe the timer'

printf 'Timer: 90 seconds a side\n' >> oven.md
GIT_AUTHOR_DATE='2026-09-24T07:00:00+00:00' GIT_COMMITTER_DATE='2026-09-24T07:00:00+00:00' \
  git commit -q -a -m 'Time the deck oven'

git switch -q main

if [ "$MERGE_SHAPE" = diverged ]; then
  printf 'Monday: two bakers\nTuesday: two bakers\n' > rota.md
  git add rota.md
  GIT_AUTHOR_DATE='2026-09-26T07:00:00+00:00' GIT_COMMITTER_DATE='2026-09-26T07:00:00+00:00' \
    git commit -q -m 'Post the rota'
fi
