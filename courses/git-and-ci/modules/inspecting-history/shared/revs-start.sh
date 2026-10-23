# A branched history with one merge in it, for practising revision selection. REVS_DIR chooses where it
# goes and REVS_SHAPE what is in it:
#   merged     main carries a --no-ff merge of weekend, plus one commit after it; evening is two
#              commits ahead of where it left and was never merged
#   ambiguous  the same, plus a tracked file named weekend, so the name is both a branch and a path
# The switches are real, so HEAD@{n} and @{-1} resolve the way the lesson shows. An existing
# repository is left alone, so pressing the setup button twice cannot rebuild it under a solution. The
# identity is --local, so a learner who has configured none still gets commits and their --global
# settings are untouched.
set -eu
: "${REVS_DIR:=/home/learner/lab/inspecting-history/revisions}"
: "${REVS_SHAPE:=merged}"
if git -C "$REVS_DIR" rev-parse --is-inside-work-tree >/dev/null 2>&1; then
  exit 0
fi
mkdir -p "$REVS_DIR"
cd "$REVS_DIR"
git init -b main -q
git config set --local user.name 'Hillside Bakery'
git config set --local user.email bakery@example.com

printf 'sourdough 12\nrye 8\n' > recipes.txt
git add recipes.txt
git commit -q -m 'Record the first order sheet'
printf 'olive 3\n' >> recipes.txt
git commit -q -a -m 'Add the olive loaf'

git switch -q -c weekend
printf 'cinnamon 6\n' > specials.txt
git add specials.txt
git commit -q -m 'Add the weekend specials'
printf 'cinnamon,2.10\n' > specials-prices.csv
git add specials-prices.csv
git commit -q -m 'Price the weekend specials'

git switch -q main
printf 'sourdough,3.20\nrye,2.80\n' > prices.csv
git add prices.csv
git commit -q -m 'Publish the first price list'

git switch -q -c evening
printf 'focaccia 4\n' > evening.txt
git add evening.txt
git commit -q -m 'Draft the evening menu'
printf 'canele 6\n' >> evening.txt
git commit -q -a -m 'Add the late pastries'

git switch -q main
printf 'Deliveries start at six\n' > delivery.txt
git add delivery.txt
git commit -q -m 'Note the delivery time'
git merge -q --no-ff -m 'Merge the weekend specials' weekend
sed -i 's/^sourdough 12$/sourdough 14/' recipes.txt
git commit -q -a -m 'Raise the sourdough order'

if [ "$REVS_SHAPE" = ambiguous ]; then
  printf 'the weekend plan\n' > weekend
  git add weekend
  git commit -q -m 'Add the weekend plan file'
fi
