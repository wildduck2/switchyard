# A repository one person started on their own machine, ready to be shared, and optionally the shared
# copy and two clones of it. REMOTES_DIR is the folder that holds everything, the original repository
# is always REMOTES_DIR/yard, the shared bare copy is REMOTES_DIR/yard.git and the two clones are
# REMOTES_DIR/day and REMOTES_DIR/night. REMOTES_SHAPE decides how far along the sharing is:
#   solo      only the original repository, with three commits on main
#   shared    the bare copy and both clones exist, everything in step
#   behind    the same, and the night clone has pushed one commit the day clone has not seen
#   diverged  the same as behind, and the day clone has a commit of its own that is not pushed
# The clones are made over file:// so that they talk to the bare repository the way a clone over any
# other transport would, instead of taking the local shortcut a plain path clone takes. The dates and
# the identities are fixed, so every commit has the same hash for everybody; the identities are
# --local, so a learner who has configured none still gets commits and their --global settings are
# untouched. An existing repository is left alone, so pressing the setup button twice cannot rebuild
# it under a solution.
set -eu
: "${REMOTES_DIR:=/home/learner/lab/remotes-and-collaboration/shared}"
: "${REMOTES_SHAPE:=solo}"
if [ -d "$REMOTES_DIR/yard/.git" ]; then
  exit 0
fi
mkdir -p "$REMOTES_DIR"
cd "$REMOTES_DIR"
rm -rf yard yard.git day night
git init -q -b main yard
cd "$REMOTES_DIR/yard"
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

if [ "$REMOTES_SHAPE" = solo ]; then
  exit 0
fi

cd "$REMOTES_DIR"
git clone -q --bare yard yard.git
git clone -q "file://$REMOTES_DIR/yard.git" day
git -C day config set --local user.name 'Day Baker'
git -C day config set --local user.email day@example.com
git clone -q "file://$REMOTES_DIR/yard.git" night
git -C night config set --local user.name 'Night Baker'
git -C night config set --local user.email night@example.com

if [ "$REMOTES_SHAPE" = shared ]; then
  exit 0
fi

cd "$REMOTES_DIR/night"
printf 'Deliveries before seven.\n' > deliveries.md
git add deliveries.md
GIT_AUTHOR_DATE='2026-09-24T07:00:00+00:00' GIT_COMMITTER_DATE='2026-09-24T07:00:00+00:00' \
  git commit -q -m 'Add the delivery window'
git push -q origin main

if [ "$REMOTES_SHAPE" = behind ]; then
  exit 0
fi

if [ "$REMOTES_SHAPE" = diverged ]; then
  cd "$REMOTES_DIR/day"
  printf 'Cooling rack: by the back door\n' > cooling.md
  git add cooling.md
  GIT_AUTHOR_DATE='2026-09-25T07:00:00+00:00' GIT_COMMITTER_DATE='2026-09-25T07:00:00+00:00' \
    git commit -q -m 'Note the cooling rack'
  exit 0
fi
