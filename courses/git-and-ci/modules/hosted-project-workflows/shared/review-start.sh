# The maintainer's side of a proposal: the project repository, the contributor's fork with a topic
# branch in it, a clone the maintainer works in, and a JSON file standing in for the proposal record.
# REVIEW_DIR is the learner's working folder. The repositories are under
# /srv/git/<the last part of REVIEW_DIR>: yard.git is the project and yard-fork.git is the fork. The
# clone is maintainer, with origin pointing at the project and a second remote, fork, pointing at the
# fork. reviews.json holds proposal 7.
# REVIEW_SHAPE decides what has happened so far:
#   open      the proposal is open and nothing has been fetched from the fork yet
#   rerolled  the proposal was fetched into refs/review/7/head, and the contributor has since
#             force-pushed a second version, so the fork's branch and the record disagree and the
#             first version survives only as an object in the maintainer's clone
# The commits have fixed dates and identities, so their hashes are the same for everybody. An
# existing working folder is left alone, so pressing the setup button twice cannot rebuild a project
# under a solution.
set -eu
: "${REVIEW_DIR:=/home/learner/lab/hosted-project-workflows/review}"
: "${REVIEW_SHAPE:=open}"
SRV="/srv/git/$(basename "$REVIEW_DIR")"
if [ -d "$REVIEW_DIR" ]; then
  exit 0
fi

sudo mkdir -p /srv/git
sudo rm -rf "$SRV"
sudo mkdir -p "$SRV"
sudo chown learner:learner "$SRV"
git init -q --bare -b main "$SRV/yard.git"

mkdir -p "$REVIEW_DIR"
cd "$REVIEW_DIR"
git init -q -b main seed
cd "$REVIEW_DIR/seed"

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
cd "$REVIEW_DIR"
rm -rf seed

git clone -q --bare "$SRV/yard.git" "$SRV/yard-fork.git"
git clone -q "$SRV/yard-fork.git" contributor
cd "$REVIEW_DIR/contributor"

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

git push -q origin specials
V1=$(git rev-parse specials)

cd "$REVIEW_DIR"
git clone -q "$SRV/yard.git" maintainer
cd "$REVIEW_DIR/maintainer"
git config set --local user.name 'Day Baker'
git config set --local user.email day@yard.example
git remote add fork "$SRV/yard-fork.git"

if [ "$REVIEW_SHAPE" = rerolled ]; then
  # the maintainer reads the first version, which is what leaves its objects in this clone
  git fetch -q fork "refs/heads/specials:refs/review/7/head"
  cd "$REVIEW_DIR/contributor"
  printf 'Monday: rye\nTuesday: olive\nFriday: seeded\n' > specials.md
  # the reroll replaces the tip rather than adding to it, which is what makes the fork's branch
  # move sideways and the review ref refuse a plain fetch
  GIT_AUTHOR_NAME='Night Baker' GIT_AUTHOR_EMAIL=night@yard.example \
    GIT_COMMITTER_NAME='Night Baker' GIT_COMMITTER_EMAIL=night@yard.example \
    GIT_AUTHOR_DATE='2026-09-25T07:00:00+00:00' GIT_COMMITTER_DATE='2026-09-25T07:00:00+00:00' \
    git commit -q -a --amend -m 'Add the Tuesday and Friday loaves'
  git push -q --force origin specials
  cd "$REVIEW_DIR/maintainer"
fi

cd "$REVIEW_DIR"
rm -rf contributor

printf '%s\n' \
  '{' \
  '  "project": "yard",' \
  '  "requests": [' \
  '    {' \
  '      "number": 7,' \
  '      "title": "A specials board",' \
  '      "branch": "specials",' \
  '      "base": "main",' \
  "      \"head\": \"$V1\"," \
  "      \"approved\": \"$V1\"," \
  '      "state": "open"' \
  '    }' \
  '  ]' \
  '}' \
  > reviews.json
