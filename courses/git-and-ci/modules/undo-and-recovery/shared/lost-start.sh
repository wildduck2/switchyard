# A repository in which something has already been lost in a way that leaves no ref and no reflog
# entry behind, so that the only way back is through the object store. LOST_DIR is the folder that
# holds it, the repository is always LOST_DIR/yard, and LOST_SHAPE decides what was lost:
#   stashed    a stash that held a modified yard.md and an untracked night.md was pushed and then
#              dropped, so its commit is dangling and the stash list is empty
#   clobbered  a three-line draft of night.md was staged and then overwritten in the worktree by a
#              one-line version which was staged on top, so the first blob is in the object store
#              and in no tree, no commit and no index entry
#   wiped      the second commit was reset away and every reflog was expired afterwards, so the
#              commit is unreachable and nothing but fsck can name it
# The dates and the identity are fixed, so every commit, stash and blob has the same hash for
# everybody; the identity is --local, so a learner who has configured none still gets commits and
# their --global settings are untouched. An existing repository is left alone, so pressing the setup
# button twice cannot rebuild it under a solution.
set -eu
: "${LOST_DIR:=/home/learner/lab/undo-and-recovery/lost}"
: "${LOST_SHAPE:=stashed}"
if [ -d "$LOST_DIR/yard/.git" ]; then
  exit 0
fi
mkdir -p "$LOST_DIR"
cd "$LOST_DIR"
rm -rf yard
git init -q -b main yard
cd "$LOST_DIR/yard"
git config set --local user.name 'Hillside Bakery'
git config set --local user.email bakery@example.com

printf 'The yard opens at five.\n' > yard.md
git add yard.md
GIT_AUTHOR_DATE='2026-09-20T07:00:00+00:00' GIT_COMMITTER_DATE='2026-09-20T07:00:00+00:00' \
  git commit -q -m 'Start the yard book'

printf 'Deck oven: 40 minutes\n' > oven.md
git add oven.md
GIT_AUTHOR_DATE='2026-09-21T07:00:00+00:00' GIT_COMMITTER_DATE='2026-09-21T07:00:00+00:00' \
  git commit -q -m 'Add the oven list'

if [ "$LOST_SHAPE" = stashed ]; then
  printf 'The yard opens at five.\nDeliveries leave at six.\n' > yard.md
  printf 'Night loaves: 20\n' > night.md
  GIT_AUTHOR_DATE='2026-09-22T07:00:00+00:00' GIT_COMMITTER_DATE='2026-09-22T07:00:00+00:00' \
    git stash push -q -u -m 'delivery window and the night list'
  # The id it prints is the one the learner has to find again, so it is not shown here.
  git stash drop > /dev/null
  exit 0
fi

if [ "$LOST_SHAPE" = clobbered ]; then
  printf 'Night loaves: 20\nRye: 12\nSeeded: 8\n' > night.md
  git add night.md
  printf 'Night loaves: 20\n' > night.md
  git add night.md
  exit 0
fi

if [ "$LOST_SHAPE" = wiped ]; then
  git reset -q --hard HEAD~1
  git reflog expire --expire=now --expire-unreachable=now --all
  exit 0
fi
