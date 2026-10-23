# A shared bare repository with two clones of it, so that one author can rewrite a branch while another is
# working on it. LEASE_DIR is the folder that holds all three and LEASE_SHAPE decides how far the race has
# got:
#   plain      everything is in sync: yard.git has main and topic, and both clones have topic checked out
#   rewritten  the day clone has amended its topic commit and has not pushed it yet
#   raced      the same, and the night clone has since pushed a commit of its own, which the day clone has
#              not fetched, so its idea of origin/topic is out of date
# The three repositories are yard.git, day and night inside LEASE_DIR. An existing set is left alone, so
# pressing the setup button twice cannot rebuild it under a solution. The dates and the identities are
# fixed, so every commit has the same hash for everybody; the identities are --local, so a learner who has
# configured none still gets commits and their --global settings are untouched.
set -eu
: "${LEASE_DIR:=/home/learner/lab/rewriting-history/lease}"
: "${LEASE_SHAPE:=plain}"
if [ -d "$LEASE_DIR/yard.git" ]; then
  exit 0
fi
mkdir -p "$LEASE_DIR"
cd "$LEASE_DIR"
git init -q --bare -b main yard.git

git clone -q yard.git day
cd "$LEASE_DIR/day"
git config set --local user.name 'Day Baker'
git config set --local user.email day@example.com
printf 'The yard opens at five.\n' > yard.md
git add yard.md
GIT_AUTHOR_DATE='2026-09-20T07:00:00+00:00' GIT_COMMITTER_DATE='2026-09-20T07:00:00+00:00' \
  git commit -q -m 'Start the yard book'
git push -q -u origin main
git switch -q -c topic
printf 'Deliveries leave at six.\n' >> yard.md
GIT_AUTHOR_DATE='2026-09-21T07:00:00+00:00' GIT_COMMITTER_DATE='2026-09-21T07:00:00+00:00' \
  git commit -q -a -m 'Note the delivery window'
git push -q -u origin topic

cd "$LEASE_DIR"
git clone -q yard.git night
cd "$LEASE_DIR/night"
git config set --local user.name 'Night Baker'
git config set --local user.email night@example.com
git switch -q topic

if [ "$LEASE_SHAPE" = plain ]; then
  exit 0
fi

# The committer date is pinned so the rewritten commit has the same hash for everybody.
cd "$LEASE_DIR/day"
GIT_AUTHOR_DATE='2026-09-21T07:00:00+00:00' GIT_COMMITTER_DATE='2026-09-22T07:00:00+00:00' \
  git commit -q --amend -m 'Note the delivery window and the gate code'

if [ "$LEASE_SHAPE" != raced ]; then
  exit 0
fi

cd "$LEASE_DIR/night"
printf 'Night loaves: 20\n' > night.md
git add night.md
GIT_AUTHOR_DATE='2026-09-23T07:00:00+00:00' GIT_COMMITTER_DATE='2026-09-23T07:00:00+00:00' \
  git commit -q -m 'Add the night loaves list'
git push -q origin topic
cd "$LEASE_DIR/day"
