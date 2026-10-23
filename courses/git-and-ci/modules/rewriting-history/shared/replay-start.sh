# A bare repository with no worktree beside it, so that branches can only be moved by writing refs.
# REPLAY_DIR is the folder that holds it and REPLAY_SHAPE decides the state:
#   plain  yard.git as it came off the build: main, the oven/timer stack, the conflicting gate branch
#          and the sign branch, none of them replayed
#   raced  the same, plus proposal.txt, a --contained proposal for main..timer printed while the stack
#          was still where it was built, after which another commit was pushed to timer, so the old
#          value the file records for that branch no longer matches
# The history is built in a scratch clone which is deleted again, so only yard.git is left behind. The
# dates and the identities are fixed, so the commits in the fixture have the same hash for everybody;
# replayed commits do not, because replay stamps a fresh committer date on each one. The repository's
# own identity is set --local, so a learner who has configured none still gets a predictable committer
# on a replay and their --global settings are untouched. An existing yard.git is left alone, so pressing
# the setup button twice cannot rebuild it under a solution.
set -eu
: "${REPLAY_DIR:=/home/learner/lab/rewriting-history/replay}"
: "${REPLAY_SHAPE:=plain}"
if [ -d "$REPLAY_DIR/yard.git" ]; then
  exit 0
fi
mkdir -p "$REPLAY_DIR"
cd "$REPLAY_DIR"
rm -rf build
git init -q -b main build
cd "$REPLAY_DIR/build"
git config set --local user.name 'Hillside Bakery'
git config set --local user.email bakery@example.com
printf 'The yard opens at five.\nDeliveries leave at six.\n' > yard.md
git add yard.md
GIT_AUTHOR_DATE='2026-09-20T07:00:00+00:00' GIT_COMMITTER_DATE='2026-09-20T07:00:00+00:00' \
  git commit -q -m 'Start the yard book'

git switch -q -c oven
printf 'Deck oven: 40 minutes\n' > oven.md
git add oven.md
GIT_AUTHOR_DATE='2026-09-21T07:00:00+00:00' GIT_COMMITTER_DATE='2026-09-21T07:00:00+00:00' \
  git commit -q -m 'Add the oven list'

git switch -q -c timer
printf 'Timer: 90 seconds a side\n' > timer.md
git add timer.md
GIT_AUTHOR_DATE='2026-09-22T07:00:00+00:00' GIT_COMMITTER_DATE='2026-09-22T07:00:00+00:00' \
  git commit -q -m 'Time the deck oven'

# gate rewrites the same line of yard.md that main rewrites, so replaying it onto main is a conflict.
git switch -q -c gate main
printf 'The yard opens at five.\nDeliveries leave at seven.\n' > yard.md
GIT_AUTHOR_DATE='2026-09-23T07:00:00+00:00' GIT_COMMITTER_DATE='2026-09-23T07:00:00+00:00' \
  git commit -q -a -m 'Move the delivery run to seven'

git switch -q -c sign main
printf 'Yard sign: closed on Sundays\n' > sign.md
git add sign.md
GIT_AUTHOR_DATE='2026-09-24T07:00:00+00:00' GIT_COMMITTER_DATE='2026-09-24T07:00:00+00:00' \
  git commit -q -m 'Put up the Sunday sign'

git switch -q main
printf 'The yard opens at five.\nDeliveries leave at half past six.\n' > yard.md
GIT_AUTHOR_DATE='2026-09-25T07:00:00+00:00' GIT_COMMITTER_DATE='2026-09-25T07:00:00+00:00' \
  git commit -q -a -m 'Move the delivery run to half past six'

cd "$REPLAY_DIR"
git clone -q --bare build yard.git
rm -rf build
git -C yard.git config set --local user.name 'Yard Server'
git -C yard.git config set --local user.email server@example.com

if [ "$REPLAY_SHAPE" = plain ]; then
  exit 0
fi

# Printed first, overtaken afterwards: the proposal is saved while the stack is still where it was
# built, and then a clone pushes one more commit to timer and is thrown away.
git -C yard.git replay --onto main --contained --ref-action=print main..timer > "$REPLAY_DIR/proposal.txt"
git clone -q yard.git stage
cd "$REPLAY_DIR/stage"
git config set --local user.name 'Night Baker'
git config set --local user.email night@example.com
git switch -q timer
printf 'Second deck: 50 minutes\n' > deck.md
git add deck.md
GIT_AUTHOR_DATE='2026-09-26T07:00:00+00:00' GIT_COMMITTER_DATE='2026-09-26T07:00:00+00:00' \
  git commit -q -m 'Add the second deck'
git push -q origin timer
cd "$REPLAY_DIR"
rm -rf stage
