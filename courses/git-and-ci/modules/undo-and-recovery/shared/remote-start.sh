# A shared bare repository with two clones beside it: the one you work in and one that was cloned
# later and has not been touched since, standing in for a backup. REMOTE_DIR is the folder that holds
# all three, the bare repository is always REMOTE_DIR/yard.git, the working clone is REMOTE_DIR/day
# and the untouched one is REMOTE_DIR/backup. REMOTE_SHAPE decides what has gone wrong:
#   plain     nothing: three commits on main, one on a gate branch, everything pushed
#   deleted   the gate branch has been deleted from the bare repository, objects and all other refs
#             intact, and the bare repository keeps no reflogs
#   index     the working clone has a staged edit and a staged new file, and its .git/index has been
#             overwritten with text that is not an index
#   damaged   one loose object is missing from the working clone, the blob holding the oven list
# The dates and the identities are fixed, so every commit has the same hash for everybody; the
# identities are --local, so a learner who has configured none still gets commits and their --global
# settings are untouched. An existing bare repository is left alone, so pressing the setup button
# twice cannot rebuild it under a solution.
set -eu
: "${REMOTE_DIR:=/home/learner/lab/undo-and-recovery/shared}"
: "${REMOTE_SHAPE:=plain}"
if [ -d "$REMOTE_DIR/yard.git" ]; then
  exit 0
fi
mkdir -p "$REMOTE_DIR"
cd "$REMOTE_DIR"
rm -rf yard.git day backup
git init -q --bare -b main yard.git
git clone -q yard.git day 2>/dev/null
cd "$REMOTE_DIR/day"
git config set --local user.name 'Day Baker'
git config set --local user.email day@example.com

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

git switch -q -c gate
printf 'Gate: check the latch nightly\n' > gate.md
git add gate.md
GIT_AUTHOR_DATE='2026-09-23T07:00:00+00:00' GIT_COMMITTER_DATE='2026-09-23T07:00:00+00:00' \
  git commit -q -m 'Start the gate notes'
git switch -q main

git push -q -u origin main
git push -q -u origin gate
cd "$REMOTE_DIR"
git clone -q yard.git backup
git -C backup config set --local user.name 'Night Baker'
git -C backup config set --local user.email night@example.com

if [ "$REMOTE_SHAPE" = deleted ]; then
  git -C yard.git update-ref -d refs/heads/gate
fi

if [ "$REMOTE_SHAPE" = index ]; then
  cd "$REMOTE_DIR/day"
  printf 'The yard opens at five.\nThe gate is locked at nine.\nDeliveries before seven.\n' > yard.md
  printf 'Night loaves: 20\n' > night.md
  git add yard.md night.md
  cd "$REMOTE_DIR"
  printf 'this is not an index file\n' > "$REMOTE_DIR/day/.git/index"
fi

if [ "$REMOTE_SHAPE" = damaged ]; then
  blob=$(git -C day rev-parse main:oven.md)
  rm -f "$REMOTE_DIR/day/.git/objects/$(echo "$blob" | cut -c1-2)/$(echo "$blob" | cut -c3-)"
fi
