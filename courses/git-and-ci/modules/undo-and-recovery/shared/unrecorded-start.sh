# A repository with work in progress of three different kinds, and a plain copy of the files beside
# it standing in for an hourly backup. UNRECORDED_DIR is the folder that holds both, the repository is
# always UNRECORDED_DIR/yard and the copy is always UNRECORDED_DIR/snapshot. UNRECORDED_SHAPE decides
# how much has already gone wrong:
#   pending  nothing has gone wrong yet: night.md is staged, oven.md has an unstaged edit and
#            notes.md is untracked, and the snapshot holds all four files
#   cleaned  the three pieces of work in progress have been lost: night.md was unstaged and deleted,
#            the edit to oven.md was discarded and notes.md was removed by git clean. Only the blob
#            the first git add wrote is still in the object store
#   pruned   the same, and then every reflog was expired and git gc --prune=now was run, so even that
#            blob is gone and the snapshot is the only copy of anything
# The snapshot is a plain file copy, not a clone, because that is what a backup usually is. The dates
# and the identity are fixed, so the commit has the same hash for everybody; the identity is --local,
# so a learner who has configured none still gets commits and their --global settings are untouched.
# An existing repository is left alone, so pressing the setup button twice cannot rebuild it under a
# solution.
set -eu
: "${UNRECORDED_DIR:=/home/learner/lab/undo-and-recovery/unrecorded}"
: "${UNRECORDED_SHAPE:=pending}"
if [ -d "$UNRECORDED_DIR/yard/.git" ]; then
  exit 0
fi
mkdir -p "$UNRECORDED_DIR"
cd "$UNRECORDED_DIR"
rm -rf yard snapshot
git init -q -b main yard
cd "$UNRECORDED_DIR/yard"
git config set --local user.name 'Hillside Bakery'
git config set --local user.email bakery@example.com

printf 'The yard opens at five.\n' > yard.md
printf 'Deck oven: 40 minutes\n' > oven.md
git add yard.md oven.md
GIT_AUTHOR_DATE='2026-09-20T07:00:00+00:00' GIT_COMMITTER_DATE='2026-09-20T07:00:00+00:00' \
  git commit -q -m 'Start the yard book'

printf 'Night loaves: 20\nRye: 12\n' > night.md
git add night.md
printf 'Deck oven: 40 minutes\nSecond deck: 50 minutes\n' > oven.md
printf 'ask about the flour delivery\n' > notes.md

mkdir -p "$UNRECORDED_DIR/snapshot"
cp ./*.md "$UNRECORDED_DIR/snapshot/"

if [ "$UNRECORDED_SHAPE" = pending ]; then
  exit 0
fi

git rm -q --cached night.md
rm night.md
git restore oven.md
git clean -qfd

if [ "$UNRECORDED_SHAPE" = cleaned ]; then
  exit 0
fi

if [ "$UNRECORDED_SHAPE" = pruned ]; then
  git reflog expire --expire=now --expire-unreachable=now --all
  git gc --prune=now -q
  exit 0
fi
