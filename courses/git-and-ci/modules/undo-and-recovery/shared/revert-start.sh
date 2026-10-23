# A shared bare repository with two clones beside it, so that a mistake can be published and then
# repaired the way a published mistake has to be repaired: with a new commit. REVERT_DIR is the folder
# that holds all three, the bare repository is always REVERT_DIR/yard.git, the clone you work in is
# REVERT_DIR/day and the colleague's clone is REVERT_DIR/night. REVERT_SHAPE decides the history:
#   plain    four commits, the third of which wrote the gate code into the book by mistake
#   scheme   the same four, plus three commits that introduced a loyalty card scheme
#   retimed  the same four, plus a commit that re-times the line the fourth one added, so that
#            reverting the fourth one conflicts
#   merged   the same four, plus a two-commit trial branch merged in with --no-ff
# Everything is pushed, and the night clone is up to date, so nothing here may be rewritten. The dates
# and the identities are fixed, so every commit has the same hash for everybody; the identities are
# --local, so a learner who has configured none still gets commits and their --global settings are
# untouched. An existing bare repository is left alone, so pressing the setup button twice cannot
# rebuild it under a solution.
set -eu
: "${REVERT_DIR:=/home/learner/lab/undo-and-recovery/published}"
: "${REVERT_SHAPE:=plain}"
if [ -d "$REVERT_DIR/yard.git" ]; then
  exit 0
fi
mkdir -p "$REVERT_DIR"
cd "$REVERT_DIR"
rm -rf yard.git day night
git init -q --bare -b main yard.git
git clone -q yard.git day 2>/dev/null
cd "$REVERT_DIR/day"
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

printf 'Gate code: 4821\n' > gate.md
git add gate.md
GIT_AUTHOR_DATE='2026-09-22T07:00:00+00:00' GIT_COMMITTER_DATE='2026-09-22T07:00:00+00:00' \
  git commit -q -m 'Write the gate code in the book'

printf 'Deck oven: 40 minutes\nSecond deck: 50 minutes\n' > oven.md
GIT_AUTHOR_DATE='2026-09-23T07:00:00+00:00' GIT_COMMITTER_DATE='2026-09-23T07:00:00+00:00' \
  git commit -q -a -m 'Add the second deck'

if [ "$REVERT_SHAPE" = scheme ]; then
  printf 'Loyalty cards: stamp per loaf\n' > cards.md
  git add cards.md
  GIT_AUTHOR_DATE='2026-09-25T07:00:00+00:00' GIT_COMMITTER_DATE='2026-09-25T07:00:00+00:00' \
    git commit -q -m 'Start the loyalty card scheme'
  printf 'Loyalty cards: stamp per loaf\nTenth loaf free\n' > cards.md
  GIT_AUTHOR_DATE='2026-09-26T07:00:00+00:00' GIT_COMMITTER_DATE='2026-09-26T07:00:00+00:00' \
    git commit -q -a -m 'Add the card reward'
  printf 'The yard opens at five.\nAsk about loyalty cards.\n' > yard.md
  GIT_AUTHOR_DATE='2026-09-27T07:00:00+00:00' GIT_COMMITTER_DATE='2026-09-27T07:00:00+00:00' \
    git commit -q -a -m 'Mention cards in the yard book'
fi

if [ "$REVERT_SHAPE" = retimed ]; then
  printf 'Deck oven: 40 minutes\nSecond deck: 55 minutes\n' > oven.md
  GIT_AUTHOR_DATE='2026-09-29T07:00:00+00:00' GIT_COMMITTER_DATE='2026-09-29T07:00:00+00:00' \
    git commit -q -a -m 'Re-time the second deck'
fi

if [ "$REVERT_SHAPE" = merged ]; then
  git switch -q -c trial
  printf 'Trial loaf: sourdough\n' > trial.md
  git add trial.md
  GIT_AUTHOR_DATE='2026-10-01T07:00:00+00:00' GIT_COMMITTER_DATE='2026-10-01T07:00:00+00:00' \
    git commit -q -m 'Start the sourdough trial'
  printf 'Trial loaf: sourdough\nBake: Tuesdays\n' > trial.md
  GIT_AUTHOR_DATE='2026-10-02T07:00:00+00:00' GIT_COMMITTER_DATE='2026-10-02T07:00:00+00:00' \
    git commit -q -a -m 'Bake the trial on Tuesdays'
  git switch -q main
  GIT_AUTHOR_DATE='2026-10-03T07:00:00+00:00' GIT_COMMITTER_DATE='2026-10-03T07:00:00+00:00' \
    git merge -q --no-ff --no-edit trial
fi

git push -q -u origin main
cd "$REVERT_DIR"
git clone -q yard.git night
git -C night config set --local user.name 'Night Baker'
git -C night config set --local user.email night@example.com
