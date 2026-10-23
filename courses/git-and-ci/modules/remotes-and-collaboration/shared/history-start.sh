# A topic branch that has been published and still needs tidying, with the author's clone and a
# reviewer's clone of the same bare repository. HISTORY_DIR is the folder that holds all three, the
# bare repository is always HISTORY_DIR/yard.git, the author works in HISTORY_DIR/day and the
# reviewer in HISTORY_DIR/night, who has the branch checked out as a local branch too.
# HISTORY_SHAPE decides how far the tidying has got:
#   messy      the specials branch is pushed with three commits, the third a fixup! for the first
#   rewritten  the same, and the author has folded the fixup in locally without pushing, so the
#              local branch and origin/specials disagree
#   raced      the same as rewritten, and the reviewer has pushed another commit onto the branch
#              that the author has not fetched, so a lease on origin/specials is out of date
#   forced     the author has folded and force-pushed, and the reviewer's clone still has the old
#              branch and has not fetched
# The dates and the identities are fixed, so every commit has the same hash for everybody; the
# identities are --local, so a learner who has configured none still gets commits and their --global
# settings are untouched. An existing bare repository is left alone, so pressing the setup button
# twice cannot rebuild it under a solution.
set -eu
: "${HISTORY_DIR:=/home/learner/lab/remotes-and-collaboration/rewrite}"
: "${HISTORY_SHAPE:=messy}"
if [ -d "$HISTORY_DIR/yard.git" ]; then
  exit 0
fi
mkdir -p "$HISTORY_DIR"
cd "$HISTORY_DIR"
rm -rf yard.git day night
git init -q --bare -b main yard.git
git clone -q "file://$HISTORY_DIR/yard.git" day 2>/dev/null
git -C day config set --local user.name 'Day Baker'
git -C day config set --local user.email day@example.com
cd "$HISTORY_DIR/day"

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

git switch -q -c specials
printf 'Monday: rye\nTuesday: sourdoug\nWednesday: olive\nThursday: seeded\nFriday: focaccia\n' > specials.md
git add specials.md
GIT_AUTHOR_DATE='2026-09-23T07:00:00+00:00' GIT_COMMITTER_DATE='2026-09-23T07:00:00+00:00' \
  git commit -q -m 'Start the specials board'
printf 'Monday: rye\nTuesday: sourdoug\nWednesday: olive\nThursday: seeded\nFriday: focaccia\nSaturday: baguette\nSunday: closed\n' > specials.md
GIT_AUTHOR_DATE='2026-09-24T07:00:00+00:00' GIT_COMMITTER_DATE='2026-09-24T07:00:00+00:00' \
  git commit -q -a -m 'Add the weekend to the board'
printf 'Monday: rye\nTuesday: sourdough\nWednesday: olive\nThursday: seeded\nFriday: focaccia\nSaturday: baguette\nSunday: closed\n' > specials.md
GIT_AUTHOR_DATE='2026-09-25T07:00:00+00:00' GIT_COMMITTER_DATE='2026-09-25T07:00:00+00:00' \
  git commit -q -a --fixup HEAD~1
git push -q -u origin specials

cd "$HISTORY_DIR"
git clone -q "file://$HISTORY_DIR/yard.git" night
git -C night config set --local user.name 'Night Baker'
git -C night config set --local user.email night@example.com
git -C night switch -q -c specials --track origin/specials

if [ "$HISTORY_SHAPE" = messy ]; then
  exit 0
fi

cd "$HISTORY_DIR/day"
GIT_SEQUENCE_EDITOR=true GIT_AUTHOR_DATE='2026-09-26T07:00:00+00:00' \
  GIT_COMMITTER_DATE='2026-09-26T07:00:00+00:00' git rebase -q -i --autosquash main

if [ "$HISTORY_SHAPE" = rewritten ]; then
  exit 0
fi

if [ "$HISTORY_SHAPE" = raced ]; then
  cd "$HISTORY_DIR/night"
  printf 'Monday: rye\nTuesday: sourdough\nWednesday: olive\nThursday: seeded\nFriday: focaccia\nSaturday: baguette\nSunday: closed\nBank holidays: closed\n' > specials.md
  GIT_AUTHOR_DATE='2026-09-27T07:00:00+00:00' GIT_COMMITTER_DATE='2026-09-27T07:00:00+00:00' \
    git commit -q -a -m 'Note the bank holidays'
  git push -q origin specials
  exit 0
fi

if [ "$HISTORY_SHAPE" = forced ]; then
  cd "$HISTORY_DIR/day"
  git push -q --force-with-lease origin specials
  exit 0
fi
