# A server willing to filter, and a repository with enough file versions to make fetching them one
# at a time look as bad as it is.
# BACK_DIR is the learner's working folder. It holds src, an ordinary repository of eight commits
# over four directories, and yard.git, a bare copy of it with uploadpack.allowFilter turned on.
# Several files are rewritten more than once, so the history holds twenty-two blobs for twelve
# paths: a backfill has something to do, and a batch size has something to divide.
# Nothing here goes near a network: both repositories are directories on this machine, reached
# through a file:// URL.
# Commits have fixed dates, identities and content, so every hash is the same for everybody.
# An existing working folder is left alone, so pressing the setup button twice cannot rebuild a
# repository under a solution.
set -eu
: "${BACK_DIR:=/home/learner/lab/sparse-and-partial/backfill}"
if [ -d "$BACK_DIR" ]; then
  exit 0
fi

mkdir -p "$BACK_DIR"
cd "$BACK_DIR"
git init -q -b main src
cd "$BACK_DIR/src"
git config set --local user.name 'Day Baker'
git config set --local user.email day@yard.example

n=0
commit() {
  n=$((n + 1))
  git add -A
  GIT_AUTHOR_DATE="2026-09-$(printf '%02d' $((7 + n)))T07:00:00+00:00" \
    GIT_COMMITTER_DATE="2026-09-$(printf '%02d' $((7 + n)))T07:00:00+00:00" \
    git commit -q -m "$1"
}

printf '%s\n' 'The yard book.' > README.md
commit 'book: start the yard book'

mkdir yard
printf '%s\n' 'The yard opens at five.' > yard/open.md
printf '%s\n' 'The gate is locked at nine.' > yard/gate.md
printf '%s\n' 'The hose is on the south wall.' > yard/hose.md
commit 'yard: opening, locking and the hose'

mkdir bakery
printf '%s\n' 'The ovens are lit at four.' > bakery/ovens.md
printf '%s\n' 'The flour comes on Tuesday.' > bakery/flour.md
printf '%s\n' 'The buns are out by seven.' > bakery/buns.md
commit 'bakery: ovens, flour and buns'

mkdir docs
printf '%s\n' 'How the yard is run.' > docs/handbook.md
printf '%s\n' 'Two hundred loaves a day.' > docs/numbers.md
printf '%s\n' 'Day on Monday, night on Friday.' > docs/rota.md
commit 'docs: handbook, numbers and rota'

mkdir tools
printf '%s\n' '#!/bin/sh' 'echo sweeping the yard' > tools/sweep.sh
printf '%s\n' '#!/bin/sh' 'echo counting the loaves' > tools/count.sh
chmod 755 tools/sweep.sh tools/count.sh
commit 'tools: sweeping and counting'

printf '%s\n' 'The compost goes out on Thursday.' >> yard/open.md
printf '%s\n' 'The second oven is lit at six.' >> bakery/ovens.md
printf '%s\n' 'The gate code changes every spring.' >> docs/handbook.md
commit 'book: a round of corrections'

# Sixty rows of stock, which comes to rather more than a kilobyte.
{
  echo 'date,item,unit,count'
  i=1
  while [ $i -le 60 ]; do
    case $((i % 4)) in
      0) item='flour,sacks' ;;
      1) item='yeast,tins' ;;
      2) item='salt,boxes' ;;
      *) item='oil,bottles' ;;
    esac
    printf '2026-09-%02d,%s,%d\n' "$(((i % 28) + 1))" "$item" "$i"
    i=$((i + 1))
  done
} > bakery/stock.csv
printf '%s\n' 'The south gate sticks in the wet.' >> yard/gate.md
printf '%s\n' 'Three hundred on market day.' >> docs/numbers.md
printf '%s\n' 'echo done' >> tools/count.sh
commit 'book: the stock list and a second round'

printf '%s\n' 'Night on Monday in December.' >> docs/rota.md
printf '%s\n' 'echo swept' >> tools/sweep.sh
commit 'book: the winter rota'

cd "$BACK_DIR"
git clone -q --bare src yard.git
git -C yard.git config set uploadpack.allowFilter true
