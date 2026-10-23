# Three commits to undo things in. UNDO_DIR chooses where the repository goes and UNDO_SHAPE what
# is pending in it:
#   clean   three commits, nothing modified
#   edits   one staged edit in recipes.txt and one unstaged edit in hours.txt
# An existing repository is left alone, so pressing the setup button twice cannot rebuild the
# history under a solution or stage an edit a learner has just discarded. The identity is --local,
# so a learner who has configured none still gets commits and their --global settings are untouched.
set -eu
: "${UNDO_DIR:=/home/learner/lab/everyday-git/undoing-changes/orders}"
: "${UNDO_SHAPE:=clean}"
if git -C "$UNDO_DIR" rev-parse --is-inside-work-tree >/dev/null 2>&1; then
  exit 0
fi
mkdir -p "$UNDO_DIR"
cd "$UNDO_DIR"
git init -b main -q
git config set --local user.name 'Hillside Bakery'
git config set --local user.email bakery@example.com

printf 'sourdough 12\nrye 8\nspelt 6\nbaguette 20\n' > recipes.txt
printf 'seven until two\n' > hours.txt
git add recipes.txt hours.txt
git commit -q -m 'Record the first order sheet'

printf 'olive 3\n' >> recipes.txt
git commit -q -a -m 'Add the olive loaf'

printf 'sourdough,3.20\nrye,2.80\n' > prices.csv
git add prices.csv
git commit -q -m 'Publish the first price list'

if [ "$UNDO_SHAPE" = edits ]; then
  sed -i 's/^rye 8$/rye 80/' recipes.txt
  git add recipes.txt
  printf 'six until two\n' > hours.txt
fi
