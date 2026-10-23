# A branch that can be replayed onto a newer main, and two that cannot replay cleanly. REBASE_DIR chooses
# where the repository goes. The history is always the same:
#   main        Start the yard book, Post the rota, Put a trainee on Monday
#   oven-timer  branched at Post the rota: Describe the timer, Time the deck oven -- both add a new file,
#               so the two commits replay onto main without a conflict
#   late-rota   branched at Post the rota: Give Monday to the night shift -- changes the same line of
#               rota.md as main's third commit, so replaying it conflicts
#   night-plan  late-rota plus Note the side door, so the first of its two commits conflicts and the
#               second does not
# The repository is left on main with a clean tree and no rebase in progress. An existing repository is
# left alone, so pressing the setup button twice cannot rebuild it under a solution. The dates and the
# identity are fixed, so every commit has the same hash for everybody; the identity is --local, so a
# learner who has configured none still gets commits and their --global settings are untouched.
set -eu
: "${REBASE_DIR:=/home/learner/lab/branches-and-merging/rebase}"
if git -C "$REBASE_DIR" rev-parse --is-inside-work-tree >/dev/null 2>&1; then
  exit 0
fi
mkdir -p "$REBASE_DIR"
cd "$REBASE_DIR"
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

git switch -q -c oven-timer
printf 'Timer runs from the wall socket.\n' > timer.md
git add timer.md
GIT_AUTHOR_DATE='2026-09-22T07:00:00+00:00' GIT_COMMITTER_DATE='2026-09-22T07:00:00+00:00' \
  git commit -q -m 'Describe the timer'

printf 'Deck oven: 40 minutes\nTimer: 90 seconds a side\n' > oven.md
git add oven.md
GIT_AUTHOR_DATE='2026-09-23T07:00:00+00:00' GIT_COMMITTER_DATE='2026-09-23T07:00:00+00:00' \
  git commit -q -m 'Time the deck oven'

git switch -q main
git switch -q -c late-rota
printf 'Monday: Night Baker\nTuesday: Day Baker\n' > rota.md
GIT_AUTHOR_DATE='2026-09-24T07:00:00+00:00' GIT_COMMITTER_DATE='2026-09-24T07:00:00+00:00' \
  git commit -q -a -m 'Give Monday to the night shift'

git switch -q -c night-plan
printf 'Night crew uses the side door.\n' > notes.md
git add notes.md
GIT_AUTHOR_DATE='2026-09-25T07:00:00+00:00' GIT_COMMITTER_DATE='2026-09-25T07:00:00+00:00' \
  git commit -q -m 'Note the side door'

git switch -q main
printf 'Monday: Day Baker and trainee\nTuesday: Day Baker\n' > rota.md
GIT_AUTHOR_DATE='2026-09-25T07:00:00+00:00' GIT_COMMITTER_DATE='2026-09-25T07:00:00+00:00' \
  git commit -q -a -m 'Put a trainee on Monday'
