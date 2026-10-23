# One commit worth copying, one that cannot be copied cleanly, and a pair to copy as a range. PICK_DIR
# chooses where the repository goes. The history is always the same:
#   main    Start the yard book, Post the rota, Put a trainee on Monday
#   hotfix  branched at Post the rota: Add the oven list, Note the delivery window, Give Monday to the
#           night shift -- the first two touch files main has not touched, the third rewrites the same
#           line of rota.md as main's third commit, so picking it conflicts
#   sweep   branched at Post the rota: Add the sweep note, Sweep the oven as well -- a two-commit range
# The repository is left on main with a clean tree and nothing in progress. An existing repository is
# left alone, so pressing the setup button twice cannot rebuild it under a solution. The dates and the
# identity are fixed, so every commit has the same hash for everybody; the identity is --local, so a
# learner who has configured none still gets commits and their --global settings are untouched.
set -eu
: "${PICK_DIR:=/home/learner/lab/branches-and-merging/pick}"
if git -C "$PICK_DIR" rev-parse --is-inside-work-tree >/dev/null 2>&1; then
  exit 0
fi
mkdir -p "$PICK_DIR"
cd "$PICK_DIR"
git init -b main -q
git config set --local user.name 'Hillside Bakery'
git config set --local user.email bakery@example.com

printf 'The yard opens at five.\n' > yard.md
git add yard.md
GIT_AUTHOR_DATE='2026-09-20T07:00:00+00:00' GIT_COMMITTER_DATE='2026-09-20T07:00:00+00:00' \
  git commit -q -m 'Start the yard book'

printf 'Monday: Day Baker\nTuesday: Day Baker\n' > rota.md
git add rota.md
GIT_AUTHOR_DATE='2026-09-21T07:00:00+00:00' GIT_COMMITTER_DATE='2026-09-21T07:00:00+00:00' \
  git commit -q -m 'Post the rota'

git switch -q -c hotfix
printf 'Deck oven: 40 minutes\n' > oven.md
git add oven.md
GIT_AUTHOR_DATE='2026-09-22T07:00:00+00:00' GIT_COMMITTER_DATE='2026-09-22T07:00:00+00:00' \
  git commit -q -m 'Add the oven list'

printf 'Deliveries leave at six.\n' >> yard.md
GIT_AUTHOR_DATE='2026-09-23T07:00:00+00:00' GIT_COMMITTER_DATE='2026-09-23T07:00:00+00:00' \
  git commit -q -a -m 'Note the delivery window'

printf 'Monday: Night Baker\nTuesday: Day Baker\n' > rota.md
GIT_AUTHOR_DATE='2026-09-24T07:00:00+00:00' GIT_COMMITTER_DATE='2026-09-24T07:00:00+00:00' \
  git commit -q -a -m 'Give Monday to the night shift'

git switch -q main
git switch -q -c sweep
printf 'Sweep at four.\n' > sweep.md
git add sweep.md
GIT_AUTHOR_DATE='2026-09-25T07:00:00+00:00' GIT_COMMITTER_DATE='2026-09-25T07:00:00+00:00' \
  git commit -q -m 'Add the sweep note'

printf 'Sweep the oven too.\n' >> sweep.md
GIT_AUTHOR_DATE='2026-09-26T07:00:00+00:00' GIT_COMMITTER_DATE='2026-09-26T07:00:00+00:00' \
  git commit -q -a -m 'Sweep the oven as well'

git switch -q main
printf 'Monday: Day Baker and trainee\nTuesday: Day Baker\n' > rota.md
GIT_AUTHOR_DATE='2026-09-27T07:00:00+00:00' GIT_COMMITTER_DATE='2026-09-27T07:00:00+00:00' \
  git commit -q -a -m 'Put a trainee on Monday'
