# A repository with three commits, a file the last commit deleted, and work in progress in two more
# files, so that every form of git restore has something to act on. RESTORE_DIR is the folder that
# holds it, the repository is always RESTORE_DIR/yard, and RESTORE_SHAPE decides the work in progress:
#   plain   the Rye line is staged in loaves.md, and rota.md has two unstaged edits, far enough apart
#           to be two separate hunks: the Monday line and the oven check at the bottom
#   staged  the same, except that the Monday edit is staged and only the oven check is unstaged, so
#           rota.md is modified in the index and in the worktree at once
# In both shapes sign.md was removed by the last commit and is still in the one before it. The dates
# and the identity are fixed, so every commit has the same hash for everybody; the identity is --local,
# so a learner who has configured none still gets commits and their --global settings are untouched. An
# existing repository is left alone, so pressing the setup button twice cannot rebuild it under a
# solution.
set -eu
: "${RESTORE_DIR:=/home/learner/lab/undo-and-recovery/restore}"
: "${RESTORE_SHAPE:=plain}"
if [ -d "$RESTORE_DIR/yard/.git" ]; then
  exit 0
fi
mkdir -p "$RESTORE_DIR"
cd "$RESTORE_DIR"
rm -rf yard
git init -q -b main yard
cd "$RESTORE_DIR/yard"
git config set --local user.name 'Hillside Bakery'
git config set --local user.email bakery@example.com

printf 'Monday: Day Baker\nTuesday: Day Baker\nWednesday: Day Baker\nThursday: Day Baker\nFriday: Day Baker\nSaturday: Day Baker\nSunday: closed\nNight shift: nobody\nOven check: Monday\n' > rota.md
git add rota.md
GIT_AUTHOR_DATE='2026-09-20T07:00:00+00:00' GIT_COMMITTER_DATE='2026-09-20T07:00:00+00:00' \
  git commit -q -m 'Post the rota'

printf 'White: 40\n' > loaves.md
printf 'Closed on Sundays\n' > sign.md
git add loaves.md sign.md
GIT_AUTHOR_DATE='2026-09-21T07:00:00+00:00' GIT_COMMITTER_DATE='2026-09-21T07:00:00+00:00' \
  git commit -q -m 'Add the loaves and the sign'

printf 'Monday: Night Baker\nTuesday: Day Baker\nWednesday: Day Baker\nThursday: Day Baker\nFriday: Day Baker\nSaturday: Day Baker\nSunday: closed\nNight shift: Monday only\nOven check: Monday\n' > rota.md
git rm -q sign.md
GIT_AUTHOR_DATE='2026-09-22T07:00:00+00:00' GIT_COMMITTER_DATE='2026-09-22T07:00:00+00:00' \
  git commit -q -a -m 'Put the night shift on Monday and take the sign down'

printf 'White: 40\nRye: 12\n' > loaves.md
git add loaves.md

if [ "$RESTORE_SHAPE" = staged ]; then
  printf 'Monday: Night Baker and a trainee\nTuesday: Day Baker\nWednesday: Day Baker\nThursday: Day Baker\nFriday: Day Baker\nSaturday: Day Baker\nSunday: closed\nNight shift: Monday only\nOven check: Monday\n' > rota.md
  git add rota.md
fi

printf 'Monday: Night Baker and a trainee\nTuesday: Day Baker\nWednesday: Day Baker\nThursday: Day Baker\nFriday: Day Baker\nSaturday: Day Baker\nSunday: closed\nNight shift: Monday only\nOven check: Friday\n' > rota.md
