# A seven-commit history with something to find in it: two authors, a side branch merged back, a
# string that appears and disappears, and a line edited after it was written. HISTORY_DIR chooses
# where it goes. The shape is the one the lesson reads, so an answer found by reading the lesson's
# output can be checked against this repository.
#
# Both identities are written with -c on the commit that needs them, so no global or local identity
# of the learner's is changed. An existing repository is left alone, so pressing the setup button
# twice cannot rebuild the history under a solution.
set -eu
: "${HISTORY_DIR:=/home/learner/lab/everyday-git/reading-history/orders}"
if git -C "$HISTORY_DIR" rev-parse --is-inside-work-tree >/dev/null 2>&1; then
  exit 0
fi
mkdir -p "$HISTORY_DIR/docs"
cd "$HISTORY_DIR"
git init -b main -q
git config set --local user.name 'John Doe'
git config set --local user.email john@example.com
night() { git -c user.name='Night Baker' -c user.email=night@example.com "$@"; }

printf 'sourdough 12\nrye 8\nspelt 6\nbaguette 20\n' > recipes.txt
printf 'Weekly order sheet\n' > docs/notes.md
git add recipes.txt docs/notes.md
git commit -q -m 'Record the first order sheet'

printf 'olive 3\n' >> recipes.txt
night commit -q -a -m 'Add the olive loaf'

sed -i 's/^sourdough 12$/sourdough 14/' recipes.txt
git commit -q -a -m 'Raise the sourdough order'

printf 'sourdough,3.20\nrye,2.80\n' > prices.csv
git add prices.csv
git commit -q -m 'Publish the first price list'

git switch -q -c weekend
printf 'cinnamon 6\nbrioche 5\n' > specials.txt
git add specials.txt
night commit -q -m 'Add the weekend specials'

git switch -q main
printf 'Deliveries start at six\n' >> docs/notes.md
git commit -q -a -m 'Note the delivery time'
git merge -q --no-ff -m 'Merge the weekend specials' weekend
