# The order sheet repository the staging tasks work in, in one of three shapes. ORDERS_DIR chooses
# where it goes and ORDERS_SHAPE what state it is left in:
#   mixed  a modified tracked file, a deleted tracked file and an untracked file, nothing staged
#   split  one committed file with two edits far enough apart to be separate hunks
#   amend  a last commit with a misspelled subject, and a file that was left out of it
# An existing repository is left alone, so pressing the setup button twice cannot undo a solution
# or append a second line. The identity is --local, so a learner who has configured none still gets
# commits, and their own --global settings are not touched.
set -eu
: "${ORDERS_DIR:=/home/learner/lab/everyday-git/staging-and-committing/orders}"
: "${ORDERS_SHAPE:=mixed}"
if git -C "$ORDERS_DIR" rev-parse --is-inside-work-tree >/dev/null 2>&1; then
  exit 0
fi
mkdir -p "$ORDERS_DIR/docs"
cd "$ORDERS_DIR"
git init -b main -q
git config set --local user.name 'Hillside Bakery'
git config set --local user.email bakery@example.com
printf 'sourdough 12\nrye 8\nspelt 6\nbaguette 20\nfocaccia 4\nbrioche 5\nciabatta 7\npretzel 9\nbagel 11\ncroissant 15\ndanish 6\nscone 10\nmuffin 8\n' > recipes.txt
printf 'Weekly order sheet\n' > docs/notes.md
git add recipes.txt docs/notes.md
git commit -q -m 'Record the first order sheet'

case "$ORDERS_SHAPE" in
  mixed)
    printf 'olive 3\n' >> recipes.txt
    rm docs/notes.md
    printf 'sourdough,3.20\nrye,2.80\n' > prices.csv
    ;;
  split)
    printf 'olive 3\n' >> recipes.txt
    git add recipes.txt
    git commit -q -m 'Add the olive loaf'
    sed -i 's/^sourdough 12$/sourdough 14/; s/^olive 3$/olive 9/' recipes.txt
    ;;
  amend)
    sed -i 's/^sourdough 12$/sourdough 14/' recipes.txt
    git add recipes.txt
    git commit -q -m 'Rase the sourdough order'
    printf 'deliveries,six\n' > docs/schedule.csv
    ;;
esac
