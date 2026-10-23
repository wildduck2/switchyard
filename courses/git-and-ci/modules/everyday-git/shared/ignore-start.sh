# A repository with expendable files in it, for practising ignore rules. IGNORE_DIR chooses where it
# goes and IGNORE_SHAPE what it starts with:
#   junk      one commit and no ignore file, so every expendable file is offered as untracked
#   excludes  an ignore file covering build/ and *.tmp, with scratch/ still offered
#   broad     an ignore file whose *.csv pattern hides a price list that has to be committed
# An existing repository is left alone, so pressing the setup button twice cannot rebuild it under a
# solution. The identity is --local, so a learner who has configured none still gets commits and
# their --global settings are untouched.
set -eu
: "${IGNORE_DIR:=/home/learner/lab/everyday-git/ignoring-files/orders}"
: "${IGNORE_SHAPE:=junk}"
if git -C "$IGNORE_DIR" rev-parse --is-inside-work-tree >/dev/null 2>&1; then
  exit 0
fi
mkdir -p "$IGNORE_DIR"
cd "$IGNORE_DIR"
git init -b main -q
git config set --local user.name 'Hillside Bakery'
git config set --local user.email bakery@example.com

printf 'sourdough 12\nrye 8\n' > recipes.txt
printf 'seven until two\n' > hours.txt
git add recipes.txt hours.txt
git commit -q -m 'Record the first order sheet'

mkdir -p build/cache
printf 'page 1\n' > build/report.pdf
printf 'warm\n' > build/cache/stamp
printf 'delivered 12\n' > delivery.log
printf 'baked 300\n' > oven.log
printf 'draft note\n' > notes.tmp

case "$IGNORE_SHAPE" in
junk)
  printf 'keep this\n' > keep.log
  printf 'BAKERY_URL=http://localhost:8080\n' > .env
  mkdir -p scratch
  printf 'an idea\n' > scratch/idea.txt
  ;;
excludes)
  mkdir -p scratch
  printf 'an idea\n' > scratch/idea.txt
  printf '%s\n' 'build/' '*.tmp' > .gitignore
  git add .gitignore
  git commit -q -m 'Ignore build output and scratch notes'
  ;;
broad)
  printf 'sourdough,3.20\nrye,2.80\n' > prices.csv
  printf '%s\n' '*.log' 'build/' '*.tmp' '*.csv' > .gitignore
  git add .gitignore
  git commit -q -m 'Ignore build output, logs and spreadsheets'
  ;;
esac
