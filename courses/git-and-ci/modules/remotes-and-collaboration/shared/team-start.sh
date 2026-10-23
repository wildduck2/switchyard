# One shared bare repository and the clones a team would have, arranged for whichever workflow is
# being practised. TEAM_DIR is the folder that holds everything and the shared repository is always
# TEAM_DIR/yard.git. TEAM_SHAPE decides who has what:
#   trunk     clones day and night, both committing straight to main: night has pushed a commit and
#             day has one of its own that has not been pushed, so day's push will be rejected
#   features  clones day and night, main untouched, and two topic branches pushed: oven-timing from
#             day and night-list from night
#   release   clone day only, main carrying a delivery window commit and a typo fix, and a
#             release/autumn branch pushed from before either of them
#   fork      the canonical repository with a maintainer clone, plus TEAM_DIR/fork.git, a second bare
#             repository standing in for a contributor's fork, and TEAM_DIR/baker, their clone, with
#             an oven-timing branch pushed to the fork and nothing pushed to the canonical one
# Every clone has fetched, so the remote-tracking refs are current except where the shape says
# otherwise. The dates and the identities are fixed, so every commit has the same hash for
# everybody; the identities are --local, so a learner who has configured none still gets commits and
# their --global settings are untouched. An existing shared repository is left alone, so pressing the
# setup button twice cannot rebuild it under a solution.
set -eu
: "${TEAM_DIR:=/home/learner/lab/remotes-and-collaboration/team}"
: "${TEAM_SHAPE:=trunk}"
if [ -d "$TEAM_DIR/yard.git" ]; then
  exit 0
fi
mkdir -p "$TEAM_DIR"
cd "$TEAM_DIR"
rm -rf yard.git day night maintainer fork.git baker
git init -q --bare -b main yard.git
git clone -q "file://$TEAM_DIR/yard.git" day 2>/dev/null
git -C day config set --local user.name 'Day Baker'
git -C day config set --local user.email day@example.com
cd "$TEAM_DIR/day"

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

if [ "$TEAM_SHAPE" = release ]; then
  git switch -q -c release/autumn
  git push -q -u origin release/autumn
  git switch -q main
  printf 'Deliveries before seven.\n' > deliveries.md
  git add deliveries.md
  GIT_AUTHOR_DATE='2026-09-23T07:00:00+00:00' GIT_COMMITTER_DATE='2026-09-23T07:00:00+00:00' \
    git commit -q -m 'Add the delivery window'
  printf 'The yard opens at five.\nThe gate is locked at nine thirty.\n' > yard.md
  GIT_AUTHOR_DATE='2026-09-24T07:00:00+00:00' GIT_COMMITTER_DATE='2026-09-24T07:00:00+00:00' \
    git commit -q -a -m 'Correct the gate hour'
  git push -q origin main
  git fetch -q
  exit 0
fi

if [ "$TEAM_SHAPE" = fork ]; then
  cd "$TEAM_DIR"
  rm -rf day
  git clone -q "file://$TEAM_DIR/yard.git" maintainer
  git -C maintainer config set --local user.name 'Yard Maintainer'
  git -C maintainer config set --local user.email maintainer@example.com
  git clone -q --bare "file://$TEAM_DIR/yard.git" fork.git
  git clone -q "file://$TEAM_DIR/fork.git" baker
  git -C baker config set --local user.name 'Rack Baker'
  git -C baker config set --local user.email rack@example.com
  cd "$TEAM_DIR/baker"
  git switch -q -c oven-timing
  printf 'Deck oven: 40 minutes\nRack oven: 25 minutes\n' > oven.md
  GIT_AUTHOR_DATE='2026-09-23T07:00:00+00:00' GIT_COMMITTER_DATE='2026-09-23T07:00:00+00:00' \
    git commit -q -a -m 'Add the rack oven timing'
  git push -q -u origin oven-timing
  exit 0
fi

cd "$TEAM_DIR"
git clone -q "file://$TEAM_DIR/yard.git" night
git -C night config set --local user.name 'Night Baker'
git -C night config set --local user.email night@example.com

if [ "$TEAM_SHAPE" = features ]; then
  cd "$TEAM_DIR/day"
  git switch -q -c oven-timing
  printf 'Deck oven: 40 minutes\nRack oven: 25 minutes\n' > oven.md
  GIT_AUTHOR_DATE='2026-09-23T07:00:00+00:00' GIT_COMMITTER_DATE='2026-09-23T07:00:00+00:00' \
    git commit -q -a -m 'Add the rack oven timing'
  git push -q -u origin oven-timing
  git switch -q main
  cd "$TEAM_DIR/night"
  git switch -q -c night-list
  printf 'Night loaves: 20\n' > night.md
  git add night.md
  GIT_AUTHOR_DATE='2026-09-24T07:00:00+00:00' GIT_COMMITTER_DATE='2026-09-24T07:00:00+00:00' \
    git commit -q -m 'Start the night list'
  git push -q -u origin night-list
  git switch -q main
  git -C "$TEAM_DIR/day" fetch -q
  git -C "$TEAM_DIR/night" fetch -q
  exit 0
fi

if [ "$TEAM_SHAPE" = trunk ]; then
  cd "$TEAM_DIR/night"
  printf 'Deliveries before seven.\n' > deliveries.md
  git add deliveries.md
  GIT_AUTHOR_DATE='2026-09-23T07:00:00+00:00' GIT_COMMITTER_DATE='2026-09-23T07:00:00+00:00' \
    git commit -q -m 'Add the delivery window'
  git push -q origin main
  cd "$TEAM_DIR/day"
  printf 'Cooling rack: by the back door\n' > cooling.md
  git add cooling.md
  GIT_AUTHOR_DATE='2026-09-24T07:00:00+00:00' GIT_COMMITTER_DATE='2026-09-24T07:00:00+00:00' \
    git commit -q -m 'Note the cooling rack'
  exit 0
fi
