# One project in several places, so that remotes can be added, renamed, pointed somewhere else and
# removed. LIFECYCLE_DIR is the folder that holds everything: LIFECYCLE_DIR/yard.git is the shared
# bare repository, LIFECYCLE_DIR/attic/yard.git is a second copy of it standing in for the address
# the project moves to, LIFECYCLE_DIR/mirror.git is another bare copy, and LIFECYCLE_DIR/day is the
# clone to work in. The server carries main, deliveries, cooling and specials; specials was pushed
# without --set-upstream, so the local branch of that name has no upstream.
# LIFECYCLE_SHAPE decides what has happened to the server:
#   plain   nothing: every address works and every branch is there
#   moved   yard.git is gone from its old address and only attic/yard.git is left, so origin's URL
#           no longer points at anything; the copy in the attic has one commit on main that the
#           clone has never seen, so a fetch from the new address brings something back
#   stale   deliveries and cooling have been deleted on the server since the clone last fetched, so
#           the clone keeps remote-tracking refs for branches that do not exist
# The dates and the identities are fixed, so every commit has the same hash for everybody; the
# identities are --local, so a learner who has configured none still gets commits and their --global
# settings are untouched. An existing clone is left alone, so pressing the setup button twice cannot
# rebuild it under a solution.
set -eu
: "${LIFECYCLE_DIR:=/home/learner/lab/remotes-and-collaboration/lifecycle}"
: "${LIFECYCLE_SHAPE:=plain}"
if [ -d "$LIFECYCLE_DIR/day/.git" ]; then
  exit 0
fi
mkdir -p "$LIFECYCLE_DIR"
cd "$LIFECYCLE_DIR"
rm -rf yard.git attic mirror.git day
git init -q --bare -b main yard.git
git clone -q "file://$LIFECYCLE_DIR/yard.git" day 2>/dev/null
git -C day config set --local user.name 'Day Baker'
git -C day config set --local user.email day@example.com
cd "$LIFECYCLE_DIR/day"

printf 'The yard opens at five.\n' > yard.md
git add yard.md
GIT_AUTHOR_DATE='2026-09-20T07:00:00+00:00' GIT_COMMITTER_DATE='2026-09-20T07:00:00+00:00' \
  git commit -q -m 'Start the yard book'

printf 'Deck oven: 40 minutes\n' > oven.md
git add oven.md
GIT_AUTHOR_DATE='2026-09-21T07:00:00+00:00' GIT_COMMITTER_DATE='2026-09-21T07:00:00+00:00' \
  git commit -q -m 'Add the oven list'

printf 'The yard opens at five.\nThe gate is locked at nine.\n' > yard.md
GIT_AUTHOR_DATE='2026-09-22T07:00:00+00:00' GIT_COMMITTER_DATE='2026-09-22T07:00:00+00:00' \
  git commit -q -a -m 'Note the gate hour'
git push -q -u origin main

git switch -q -c deliveries
printf 'Deliveries before seven.\n' > deliveries.md
git add deliveries.md
GIT_AUTHOR_DATE='2026-09-23T07:00:00+00:00' GIT_COMMITTER_DATE='2026-09-23T07:00:00+00:00' \
  git commit -q -m 'Add the delivery window'
git push -q -u origin deliveries

git switch -q main
git switch -q -c cooling
printf 'Cooling rack: by the back door\n' > cooling.md
git add cooling.md
GIT_AUTHOR_DATE='2026-09-24T07:00:00+00:00' GIT_COMMITTER_DATE='2026-09-24T07:00:00+00:00' \
  git commit -q -m 'Note the cooling rack'
git push -q -u origin cooling

git switch -q main
git switch -q -c specials
printf 'Monday: rye\n' > specials.md
git add specials.md
GIT_AUTHOR_DATE='2026-09-25T07:00:00+00:00' GIT_COMMITTER_DATE='2026-09-25T07:00:00+00:00' \
  git commit -q -m 'Start the specials board'
git push -q origin specials
git switch -q main
git branch -q -D deliveries cooling
git fetch -q

cd "$LIFECYCLE_DIR"
git clone -q --bare "file://$LIFECYCLE_DIR/yard.git" mirror.git
mkdir -p attic
git clone -q --bare "file://$LIFECYCLE_DIR/yard.git" attic/yard.git

if [ "$LIFECYCLE_SHAPE" = moved ]; then
  git clone -q "file://$LIFECYCLE_DIR/attic/yard.git" hand
  git -C hand config set --local user.name 'Night Baker'
  git -C hand config set --local user.email night@example.com
  printf 'The yard opens at five.\nThe gate is locked at nine.\nWinter hours start in November.\n' > hand/yard.md
  GIT_AUTHOR_DATE='2026-09-26T07:00:00+00:00' GIT_COMMITTER_DATE='2026-09-26T07:00:00+00:00' \
    git -C hand commit -q -a -m 'Add the winter hours'
  git -C hand push -q origin main
  rm -rf hand
  rm -rf "$LIFECYCLE_DIR/yard.git"
  exit 0
fi

if [ "$LIFECYCLE_SHAPE" = stale ]; then
  git -C "$LIFECYCLE_DIR/yard.git" update-ref -d refs/heads/deliveries
  git -C "$LIFECYCLE_DIR/yard.git" update-ref -d refs/heads/cooling
  exit 0
fi
