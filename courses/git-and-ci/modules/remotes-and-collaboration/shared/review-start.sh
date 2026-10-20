# A shared bare repository with the author's clone and the reviewer's clone, set up to stand in for a
# pull request without a hosting service. REVIEW_DIR is the folder that holds all three, the bare
# repository is always REVIEW_DIR/yard.git, the author works in REVIEW_DIR/day and the reviewer in
# REVIEW_DIR/night. Both clones have fetched, so their remote-tracking refs are current.
# REVIEW_SHAPE decides how far the proposal has got:
#   base      three commits on main and nothing proposed yet
#   proposed  a specials branch of two commits has been pushed, and main has moved on by one commit
#             since the branch started, so the two-dot and three-dot diffs differ
#   reviewed  the same, and the reviewer has pushed a review record on an orphan reviews branch
# The dates and the identities are fixed, so every commit has the same hash for everybody; the
# identities are --local, so a learner who has configured none still gets commits and their --global
# settings are untouched. An existing bare repository is left alone, so pressing the setup button
# twice cannot rebuild it under a solution.
set -eu
: "${REVIEW_DIR:=/home/learner/lab/remotes-and-collaboration/proposal}"
: "${REVIEW_SHAPE:=base}"
if [ -d "$REVIEW_DIR/yard.git" ]; then
  exit 0
fi
mkdir -p "$REVIEW_DIR"
cd "$REVIEW_DIR"
rm -rf yard.git day night
git init -q --bare -b main yard.git
git clone -q "file://$REVIEW_DIR/yard.git" day 2>/dev/null
git -C day config set --local user.name 'Day Baker'
git -C day config set --local user.email day@example.com
cd "$REVIEW_DIR/day"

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

cd "$REVIEW_DIR"
git clone -q "file://$REVIEW_DIR/yard.git" night
git -C night config set --local user.name 'Night Baker'
git -C night config set --local user.email night@example.com

if [ "$REVIEW_SHAPE" = base ]; then
  exit 0
fi

cd "$REVIEW_DIR/day"
git switch -q -c specials
printf 'Monday: rye\nTuesday: sourdough\n' > specials.md
git add specials.md
GIT_AUTHOR_DATE='2026-09-23T07:00:00+00:00' GIT_COMMITTER_DATE='2026-09-23T07:00:00+00:00' \
  git commit -q -m 'Start the specials board'
printf 'Monday: rye\nTuesday: sourdough\nWednesday: olive\n' > specials.md
GIT_AUTHOR_DATE='2026-09-24T07:00:00+00:00' GIT_COMMITTER_DATE='2026-09-24T07:00:00+00:00' \
  git commit -q -a -m 'Add Wednesday to the specials'
git push -q -u origin specials

cd "$REVIEW_DIR/night"
printf 'Deliveries before seven.\n' > deliveries.md
git add deliveries.md
GIT_AUTHOR_DATE='2026-09-25T07:00:00+00:00' GIT_COMMITTER_DATE='2026-09-25T07:00:00+00:00' \
  git commit -q -m 'Add the delivery window'
git push -q origin main

if [ "$REVIEW_SHAPE" = reviewed ]; then
  git switch -q --orphan reviews
  mkdir -p reviews
  printf 'Review of specials\n\n- Thursday is missing from the board.\n- Everything else reads well.\n' > reviews/specials.md
  git add reviews/specials.md
  GIT_AUTHOR_DATE='2026-09-26T07:00:00+00:00' GIT_COMMITTER_DATE='2026-09-26T07:00:00+00:00' \
    git commit -q -m 'Review the specials branch'
  git push -q -u origin reviews
  git switch -q main
fi

git -C "$REVIEW_DIR/day" fetch -q
git -C "$REVIEW_DIR/night" fetch -q
