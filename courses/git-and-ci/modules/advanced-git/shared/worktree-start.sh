# A small repository with a side branch, in a folder of its own so that linked worktrees can be added
# beside it. WORKTREE_DIR is that folder and the repository itself is WORKTREE_DIR/yard; WORKTREE_SHAPE
# decides what is already linked to it:
#   plain  nothing but the repository
#   added  two linked worktrees beside it, yard-signs on the branch signs and yard-look detached at main
# main has three commits and signs has one of its own, branched after the second. An existing repository
# is left alone, so pressing the setup button twice cannot rebuild it under a solution. The dates and the
# identity are fixed, so every commit has the same hash for everybody; the identity is --local, so a
# learner who has configured none still gets commits and their --global settings are untouched.
set -eu
: "${WORKTREE_DIR:=/home/learner/lab/advanced-git/worktrees}"
: "${WORKTREE_SHAPE:=plain}"
if git -C "$WORKTREE_DIR/yard" rev-parse --is-inside-work-tree >/dev/null 2>&1; then
  exit 0
fi
mkdir -p "$WORKTREE_DIR/yard"
cd "$WORKTREE_DIR/yard"
git init -b main -q
git config set --local user.name 'Hillside Bakery'
git config set --local user.email bakery@example.com

printf 'The yard opens at five.\n' > yard.md
git add -A
GIT_AUTHOR_DATE='2026-09-20T07:00:00+00:00' GIT_COMMITTER_DATE='2026-09-20T07:00:00+00:00' \
  git commit -q -m 'Start the yard book'

printf 'Deck oven: 40 minutes\nRack oven: 25 minutes\n' > oven.md
git add -A
GIT_AUTHOR_DATE='2026-09-21T07:00:00+00:00' GIT_COMMITTER_DATE='2026-09-21T07:00:00+00:00' \
  git commit -q -m 'Add the oven list'

git switch -q -c signs
printf 'Counter sign: open at seven.\n' > sign.md
git add -A
GIT_AUTHOR_DATE='2026-09-22T07:00:00+00:00' GIT_COMMITTER_DATE='2026-09-22T07:00:00+00:00' \
  git commit -q -m 'Write the counter sign'

git switch -q main
printf 'Deliveries leave at six.\n' >> yard.md
git add -A
GIT_AUTHOR_DATE='2026-09-23T07:00:00+00:00' GIT_COMMITTER_DATE='2026-09-23T07:00:00+00:00' \
  git commit -q -m 'Note the delivery window'

if [ "$WORKTREE_SHAPE" = added ]; then
  git worktree add -q ../yard-signs signs
  git worktree add -q --detach ../yard-look main
fi
