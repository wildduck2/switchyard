# Two histories to ask ancestry questions about. ANCESTRY_DIR chooses where the repository goes and
# ANCESTRY_SHAPE which history is built in it:
#   crossed    main and night-rota each merged what the other had at the time, so the pair has two
#              merge bases; oven-timer branched off the same commit earlier and was never merged
#   rewritten  main's second commit was amended after night-rota branched off it, so the commit the
#              branch really started from survives only in main's reflog
# The branches touch different files, so no merge in either shape conflicts. An existing repository is
# left alone, so pressing the setup button twice cannot rebuild it under a solution. The dates and the
# identity are fixed, so every commit has the same hash for everybody; the identity is --local, so a
# learner who has configured none still gets commits and their --global settings are untouched.
set -eu
: "${ANCESTRY_DIR:=/home/learner/lab/merge-engine/ancestry}"
: "${ANCESTRY_SHAPE:=crossed}"
if git -C "$ANCESTRY_DIR" rev-parse --is-inside-work-tree >/dev/null 2>&1; then
  exit 0
fi
mkdir -p "$ANCESTRY_DIR"
cd "$ANCESTRY_DIR"
git init -b main -q
git config set --local user.name 'Hillside Bakery'
git config set --local user.email bakery@example.com

printf 'The yard opens at five.\n' > yard.md
git add yard.md
GIT_AUTHOR_DATE='2026-09-20T07:00:00+00:00' GIT_COMMITTER_DATE='2026-09-20T07:00:00+00:00' \
  git commit -q -m 'Start the yard book'

if [ "$ANCESTRY_SHAPE" = rewritten ]; then
  printf 'Monday: Day Baker\n' > rota.md
  git add rota.md
  GIT_AUTHOR_DATE='2026-09-21T07:00:00+00:00' GIT_COMMITTER_DATE='2026-09-21T07:00:00+00:00' \
    git commit -q -m 'Post the rota'

  git switch -q -c night-rota
  printf 'Wednesday: Night Baker\n' > night.md
  git add night.md
  GIT_AUTHOR_DATE='2026-09-22T07:00:00+00:00' GIT_COMMITTER_DATE='2026-09-22T07:00:00+00:00' \
    git commit -q -m 'Add the night list'

  git switch -q main
  printf 'Tuesday: Day Baker\n' >> rota.md
  GIT_AUTHOR_DATE='2026-09-21T08:00:00+00:00' GIT_COMMITTER_DATE='2026-09-21T08:00:00+00:00' \
    git commit -q -a --amend -m 'Post the rota for the week'
  exit 0
fi

printf 'Monday: Day Baker\nTuesday: Day Baker\n' > rota.md
git add rota.md
GIT_AUTHOR_DATE='2026-09-21T07:00:00+00:00' GIT_COMMITTER_DATE='2026-09-21T07:00:00+00:00' \
  git commit -q -m 'Post the rota'

git switch -q -c oven-timer
printf 'Deck oven: 40 minutes\n' > oven.md
git add oven.md
GIT_AUTHOR_DATE='2026-09-22T07:00:00+00:00' GIT_COMMITTER_DATE='2026-09-22T07:00:00+00:00' \
  git commit -q -m 'Add the oven list'

git switch -q main
printf 'Deliveries leave at six.\n' >> yard.md
GIT_AUTHOR_DATE='2026-09-23T07:00:00+00:00' GIT_COMMITTER_DATE='2026-09-23T07:00:00+00:00' \
  git commit -q -a -m 'Note the delivery window'

git switch -q -c night-rota main~1
printf 'Wednesday: Night Baker\n' >> rota.md
GIT_AUTHOR_DATE='2026-09-24T07:00:00+00:00' GIT_COMMITTER_DATE='2026-09-24T07:00:00+00:00' \
  git commit -q -a -m 'Add a night Wednesday'

# the two sides merge each other: night-rota takes main as it stands, then main takes the commit
# night-rota had before that merge, which is what a second person would have had checked out
GIT_AUTHOR_DATE='2026-09-25T07:00:00+00:00' GIT_COMMITTER_DATE='2026-09-25T07:00:00+00:00' \
  git merge -q --no-edit main
theirs=$(git rev-parse --short night-rota^1)
git switch -q main
GIT_AUTHOR_DATE='2026-09-26T07:00:00+00:00' GIT_COMMITTER_DATE='2026-09-26T07:00:00+00:00' \
  git merge -q --no-edit "$theirs"
