# One repository with enough directories for a sparse checkout to be worth doing, and two branches
# that change the same line of a file in one of them.
# PATT_DIR is the learner's working folder. It holds book, a repository with four top-level
# directories and a nested one, and a branch called nightwork whose change to docs/handbook.md
# collides with the one on main.
# Nothing here goes near a network: the repository is a directory on this machine.
# Commits have fixed dates, identities and content, so every hash is the same for everybody.
# An existing working folder is left alone, so pressing the setup button twice cannot rebuild a
# repository under a solution.
set -eu
: "${PATT_DIR:=/home/learner/lab/sparse-and-partial/patterns}"
if [ -d "$PATT_DIR" ]; then
  exit 0
fi

mkdir -p "$PATT_DIR"
cd "$PATT_DIR"
git init -q -b main book
cd "$PATT_DIR/book"
git config set --local user.name 'Day Baker'
git config set --local user.email day@yard.example

n=0
commit() {
  n=$((n + 1))
  git add -A
  GIT_AUTHOR_DATE="2026-09-$(printf '%02d' $((9 + n)))T07:00:00+00:00" \
    GIT_COMMITTER_DATE="2026-09-$(printf '%02d' $((9 + n)))T07:00:00+00:00" \
    git commit -q -m "$1"
}

printf '%s\n' 'The yard book.' > README.md
commit 'book: start the yard book'

mkdir yard
printf '%s\n' 'The yard opens at five.' > yard/open.md
printf '%s\n' 'The gate is locked at nine.' > yard/gate.md
commit 'yard: opening and locking'

mkdir -p bakery/recipes
printf '%s\n' 'The ovens are lit at four.' > bakery/ovens.md
printf '%s\n' 'The flour comes on Tuesday.' > bakery/flour.md
printf '%s\n' 'Bread: flour, water, salt, time.' > bakery/recipes/bread.md
printf '%s\n' 'Buns: bread, plus sugar.' > bakery/recipes/buns.md
commit 'bakery: ovens, flour and two recipes'

mkdir docs
printf '%s\n' 'How the yard runs, for new hands.' > docs/handbook.md
printf '%s\n' 'Who to telephone when the gate sticks.' > docs/numbers.md
commit 'docs: the handbook and the numbers'

mkdir tools
printf '%s\n' '#!/bin/sh' 'echo "sweeping the yard"' > tools/sweep.sh
chmod 644 tools/sweep.sh
printf '%s\n' '#!/bin/sh' 'echo "counting the buns"' > tools/count.sh
chmod 644 tools/count.sh
commit 'tools: sweep and count'

printf '%s\n' 'The compost goes out on Thursday.' >> yard/open.md
commit 'yard: note the compost day'

git switch -q -c nightwork
printf '%s\n' 'Night shift keeps the keys.' >> docs/handbook.md
printf '%s\n' 'The night oven runs until two.' >> bakery/ovens.md
commit 'docs: the night shift keeps the keys'

git switch -q main
printf '%s\n' 'Day shift keeps the keys.' >> docs/handbook.md
commit 'docs: the day shift keeps the keys'
