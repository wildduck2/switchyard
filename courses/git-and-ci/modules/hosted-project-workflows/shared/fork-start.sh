# A project repository, a fork of it, a clone of the fork with both remotes wired up, and a JSON file
# standing in for the list of proposed changes a hosting service would keep.
# FORK_DIR is the learner's working folder. The repositories are under
# /srv/git/<the last part of FORK_DIR>: yard.git is the project (upstream), and yard-fork.git is the
# fork, a bare clone of it. The clone is work, with origin pointing at the fork and upstream at the
# project. reviews.json is the proposal list.
# FORK_SHAPE decides how far along the contribution is:
#   fresh   nothing but the project repository and an empty proposal list
#   forked  the fork, the clone and both remotes exist; no contribution has been made yet
#   behind  as forked, plus a topic branch specials pushed to the fork, a proposal naming its tip,
#           and two commits the project gained afterwards, so the fork and the topic are behind
# The commits have fixed dates and identities, so their hashes are the same for everybody. An
# existing working folder is left alone, so pressing the setup button twice cannot rebuild a project
# under a solution.
set -eu
: "${FORK_DIR:=/home/learner/lab/hosted-project-workflows/fork}"
: "${FORK_SHAPE:=fresh}"
SRV="/srv/git/$(basename "$FORK_DIR")"
if [ -d "$FORK_DIR" ]; then
  exit 0
fi

sudo mkdir -p /srv/git
sudo rm -rf "$SRV"
sudo mkdir -p "$SRV"
sudo chown learner:learner "$SRV"
git init -q --bare -b main "$SRV/yard.git"

mkdir -p "$FORK_DIR"
cd "$FORK_DIR"
git init -q -b main seed
cd "$FORK_DIR/seed"

day() {
  GIT_AUTHOR_NAME='Day Baker' GIT_AUTHOR_EMAIL=day@yard.example \
    GIT_COMMITTER_NAME='Day Baker' GIT_COMMITTER_EMAIL=day@yard.example \
    GIT_AUTHOR_DATE="$1T07:00:00+00:00" GIT_COMMITTER_DATE="$1T07:00:00+00:00" \
    git commit -q -a -m "$2"
}

printf 'The yard opens at five.\n' > yard.md
git add yard.md
day 2026-09-20 'Start the yard book'

printf 'Deck oven: 40 minutes\n' > oven.md
git add oven.md
day 2026-09-21 'Add the oven list'

printf 'The yard opens at five.\nThe gate is locked at nine.\n' > yard.md
day 2026-09-22 'Note the gate hour'

git push -q "$SRV/yard.git" main
cd "$FORK_DIR"
rm -rf seed

printf '%s\n' \
  '{' \
  '  "project": "yard",' \
  '  "requests": []' \
  '}' \
  > reviews.json

if [ "$FORK_SHAPE" = fresh ]; then
  exit 0
fi

# the fork is a bare clone of the project, taken before the project moved on
git clone -q --bare "$SRV/yard.git" "$SRV/yard-fork.git"
git clone -q "$SRV/yard-fork.git" "$FORK_DIR/work"
cd "$FORK_DIR/work"
git config set --local user.name 'Night Baker'
git config set --local user.email night@yard.example
git remote add upstream "$SRV/yard.git"
git fetch -q upstream

if [ "$FORK_SHAPE" = forked ]; then
  exit 0
fi

night() {
  GIT_AUTHOR_NAME='Night Baker' GIT_AUTHOR_EMAIL=night@yard.example \
    GIT_COMMITTER_NAME='Night Baker' GIT_COMMITTER_EMAIL=night@yard.example \
    GIT_AUTHOR_DATE="$1T07:00:00+00:00" GIT_COMMITTER_DATE="$1T07:00:00+00:00" \
    git commit -q -a -m "$2"
}

git switch -q -c specials
printf 'Monday: rye\n' > specials.md
git add specials.md
night 2026-09-23 'Start the specials board'

printf 'Monday: rye\nTuesday: olive\n' > specials.md
night 2026-09-24 'Add the Tuesday loaf'

git push -q -u origin specials
HEAD_SHA=$(git rev-parse specials)
git switch -q main

# the project moves on after the fork was taken, which is what leaves the fork behind
cd "$FORK_DIR"
git clone -q "$SRV/yard.git" maintainer
cd "$FORK_DIR/maintainer"
printf 'Thursday: delivery at six\n' > delivery.md
git add delivery.md
day 2026-09-25 'Add the delivery list'
printf 'The yard opens at five.\nThe gate is locked at nine.\nCompost goes out on Thursday.\n' > yard.md
day 2026-09-26 'Note the compost day'
git push -q origin main
cd "$FORK_DIR"
rm -rf maintainer

printf '%s\n' \
  '{' \
  '  "project": "yard",' \
  '  "requests": [' \
  '    {' \
  '      "number": 7,' \
  '      "title": "A specials board",' \
  '      "branch": "specials",' \
  '      "base": "main",' \
  "      \"head\": \"$HEAD_SHA\"," \
  "      \"approved\": \"$HEAD_SHA\"," \
  '      "state": "open"' \
  '    }' \
  '  ]' \
  '}' \
  > reviews.json

cd "$FORK_DIR/work"
git fetch -q upstream
