# A small repository with three commits and some work in progress, so that a reset has something to
# move in all three places at once. RESET_DIR is the folder that holds it, the repository is always
# RESET_DIR/yard, and RESET_SHAPE decides what is going on in it:
#   plain       the Rye line is staged in loaves.md, the Thursday line is an unstaged edit in rota.md,
#               and notes.md is untracked
#   tidy        the Rye line is staged, rota.md is as committed, notes.md is untracked
#   staged      both edits are staged, notes.md is untracked
#   committed   the Thursday line is already a fourth commit and the tree is clean, notes.md untracked
#   conflicted  a merge of the night branch has stopped with a conflict in rota.md, notes.md untracked
# The dates and the identity are fixed, so every commit has the same hash for everybody; the identity is
# --local, so a learner who has configured none still gets commits and their --global settings are
# untouched. An existing repository is left alone, so pressing the setup button twice cannot rebuild it
# under a solution.
set -eu
: "${RESET_DIR:=/home/learner/lab/undo-and-recovery/reset}"
: "${RESET_SHAPE:=plain}"
if [ -d "$RESET_DIR/yard/.git" ]; then
  exit 0
fi
mkdir -p "$RESET_DIR"
cd "$RESET_DIR"
rm -rf yard
git init -q -b main yard
cd "$RESET_DIR/yard"
git config set --local user.name 'Hillside Bakery'
git config set --local user.email bakery@example.com

printf 'Monday: Day Baker\n' > rota.md
git add rota.md
GIT_AUTHOR_DATE='2026-09-20T07:00:00+00:00' GIT_COMMITTER_DATE='2026-09-20T07:00:00+00:00' \
  git commit -q -m 'Post the rota'

printf 'Monday: Day Baker\nTuesday: Day Baker\n' > rota.md
printf 'White: 40\n' > loaves.md
git add rota.md loaves.md
GIT_AUTHOR_DATE='2026-09-21T07:00:00+00:00' GIT_COMMITTER_DATE='2026-09-21T07:00:00+00:00' \
  git commit -q -m 'Add Tuesday and the loaves'

printf 'Monday: Day Baker\nTuesday: Day Baker\nWednesday: Day Baker\n' > rota.md
GIT_AUTHOR_DATE='2026-09-22T07:00:00+00:00' GIT_COMMITTER_DATE='2026-09-22T07:00:00+00:00' \
  git commit -q -a -m 'Add Wednesday'

printf 'ask about the oven\n' > notes.md

if [ "$RESET_SHAPE" = committed ]; then
  printf 'Monday: Day Baker\nTuesday: Day Baker\nWednesday: Day Baker\nThursday: ?\n' > rota.md
  GIT_AUTHOR_DATE='2026-09-23T07:00:00+00:00' GIT_COMMITTER_DATE='2026-09-23T07:00:00+00:00' \
    git commit -q -a -m 'Pencil in Thursday'
  exit 0
fi

if [ "$RESET_SHAPE" = conflicted ]; then
  git switch -q -c night HEAD~1
  printf 'Monday: Day Baker\nTuesday: Night Baker\n' > rota.md
  GIT_AUTHOR_DATE='2026-09-23T07:00:00+00:00' GIT_COMMITTER_DATE='2026-09-23T07:00:00+00:00' \
    git commit -q -a -m 'Put the night shift on Tuesday'
  git switch -q main
  # Leaves MERGE_HEAD and a conflicted rota.md behind, which is the point of this shape.
  git merge night > /dev/null 2>&1 || true
  exit 0
fi

printf 'White: 40\nRye: 12\n' > loaves.md
git add loaves.md

if [ "$RESET_SHAPE" = tidy ]; then
  exit 0
fi

printf 'Monday: Day Baker\nTuesday: Day Baker\nWednesday: Day Baker\nThursday: ?\n' > rota.md
if [ "$RESET_SHAPE" = staged ]; then
  git add rota.md
fi
