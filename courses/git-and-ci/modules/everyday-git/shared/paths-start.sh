# One commit holding a small project, for practising moves and removals. PATHS_DIR chooses where it
# goes and PATHS_SHAPE what state the working tree is in:
#   plain      everything tracked and committed, nothing pending
#   halfmoved  the same, except hours.txt has already been renamed to opening.txt outside Git
# An existing repository is left alone, so pressing the setup button twice cannot rebuild it under a
# solution. The identity is --local, so a learner who has configured none still gets commits and
# their --global settings are untouched.
set -eu
: "${PATHS_DIR:=/home/learner/lab/everyday-git/moving-and-removing/orders}"
: "${PATHS_SHAPE:=plain}"
if git -C "$PATHS_DIR" rev-parse --is-inside-work-tree >/dev/null 2>&1; then
  exit 0
fi
mkdir -p "$PATHS_DIR/docs/2026"
cd "$PATHS_DIR"
git init -b main -q
git config set --local user.name 'Hillside Bakery'
git config set --local user.email bakery@example.com

printf 'sourdough 12\nrye 8\nspelt 6\nolive 3\n' > recipes.txt
printf 'seven until two\n' > hours.txt
printf 'sourdough,3.20\nrye,2.80\n' > prices.csv
printf 'Weekly order sheet\n' > docs/notes.md
printf 'Open the second oven\n' > docs/2026/plan.md
printf 'BAKERY_PORT=8080\n' > local.env
git add .
git commit -q -m 'Record the first order sheet'

if [ "$PATHS_SHAPE" = halfmoved ]; then
  mv hours.txt opening.txt
fi
