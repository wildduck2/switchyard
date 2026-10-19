# Three commits with unfinished work around them, for practising the stash. STASH_DIR chooses where
# the repository goes and STASH_SHAPE what state it is in:
#   pending   a staged edit, an unstaged edit and an untracked file, nothing stashed
#   stashed   the same work already stashed as "evening prices", and a clean tree
#   diverged  a stash made at the third commit, plus a fourth commit that touches the same line
# An existing repository is left alone, so pressing the setup button twice cannot rebuild it under a
# solution or stash work a learner has just restored. The identity is --local, so a learner who has
# configured none still gets commits and their --global settings are untouched.
set -eu
: "${STASH_DIR:=/home/learner/lab/everyday-git/stashing/orders}"
: "${STASH_SHAPE:=pending}"
if git -C "$STASH_DIR" rev-parse --is-inside-work-tree >/dev/null 2>&1; then
  exit 0
fi
mkdir -p "$STASH_DIR"
cd "$STASH_DIR"
git init -b main -q
git config set --local user.name 'Hillside Bakery'
git config set --local user.email bakery@example.com

printf 'sourdough 12\nrye 8\nspelt 6\n' > recipes.txt
printf 'seven until two\n' > hours.txt
git add recipes.txt hours.txt
git commit -q -m 'Record the first order sheet'

printf 'olive 3\n' >> recipes.txt
git commit -q -a -m 'Add the olive loaf'

printf 'sourdough,3.20\nrye,2.80\n' > prices.csv
git add prices.csv
git commit -q -m 'Publish the first price list'

# The unfinished work every shape starts from: one staged edit, one unstaged edit, one new file.
printf 'nine until three\n' > hours.txt
git add hours.txt
sed -i 's/^rye 8$/rye 9/' recipes.txt
printf 'cinnamon 4\n' > specials.txt

case "$STASH_SHAPE" in
stashed)
  rm specials.txt
  git stash push -q -m 'evening prices'
  ;;
diverged)
  rm specials.txt
  git stash push -q -m 'rye nine'
  sed -i 's/^rye 8$/rye 11/' recipes.txt
  git commit -q -a -m 'Raise the rye order'
  ;;
esac
