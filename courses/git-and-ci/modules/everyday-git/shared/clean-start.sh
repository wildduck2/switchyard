# A repository with three kinds of expendable file in it, for practising git clean. CLEAN_DIR chooses
# where it goes and CLEAN_SHAPE what is in the way:
#   messy     untracked files, an untracked directory, and ignored build output
#   vendored  the same, plus a nested repository at vendor/lib
# An existing repository is left alone, so pressing the setup button twice cannot put back files a
# learner has just cleaned. The identity is --local, so a learner who has configured none still gets
# commits and their --global settings are untouched.
set -eu
: "${CLEAN_DIR:=/home/learner/lab/everyday-git/cleaning/orders}"
: "${CLEAN_SHAPE:=messy}"
if git -C "$CLEAN_DIR" rev-parse --is-inside-work-tree >/dev/null 2>&1; then
  exit 0
fi
mkdir -p "$CLEAN_DIR"
cd "$CLEAN_DIR"
git init -b main -q
git config set --local user.name 'Hillside Bakery'
git config set --local user.email bakery@example.com

printf 'sourdough 12\nrye 8\n' > recipes.txt
printf 'seven until two\n' > hours.txt
printf '%s\n' '*.log' 'build/' > .gitignore
git add .
git commit -q -m 'Record the first order sheet'

mkdir -p build/cache scratch/more
printf 'draft note\n' > notes.tmp
printf 'a draft\n' > draft.txt
printf 'an idea\n' > scratch/idea.txt
printf 'deeper\n' > scratch/more/deep.txt
printf 'delivered 12\n' > delivery.log
printf 'page 1\n' > build/report.pdf
printf 'warm\n' > build/cache/stamp

if [ "$CLEAN_SHAPE" = vendored ]; then
  mkdir -p vendor/lib
  git init -q -b main vendor/lib
  printf 'vendored\n' > vendor/lib/tool.sh
fi
