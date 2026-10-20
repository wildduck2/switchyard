# Two bare repositories standing in for servers, one of which is willing to filter what it sends.
# PART_DIR is the learner's working folder. It holds yard.git, a bare repository with
# uploadpack.allowFilter turned on; plain.git, the same history on a server that has not turned it
# on; and src, the ordinary repository both were made from.
# The history is seven commits over six files. Five of the files are a line or two long and one,
# the stock list, is over a kilobyte in both of its versions, so a filter that goes by size has
# something to leave behind as well as something to send.
# Nothing here goes near a network: every repository is a directory on this machine, reached
# through file:// URLs.
# Commits have fixed dates, identities and content, so every hash is the same for everybody.
# An existing working folder is left alone, so pressing the setup button twice cannot rebuild a
# repository under a solution.
set -eu
: "${PART_DIR:=/home/learner/lab/sparse-and-partial/promisors}"
if [ -d "$PART_DIR" ]; then
  exit 0
fi

mkdir -p "$PART_DIR"
cd "$PART_DIR"
git init -q -b main src
cd "$PART_DIR/src"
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

# Sixty rows of stock, which comes to rather more than a kilobyte. The argument is added to every
# count, so the second version of the list differs from the first on every line.
stock() {
  echo 'date,item,unit,count'
  i=1
  while [ $i -le 60 ]; do
    case $((i % 4)) in
      0) item='flour,sacks' ;;
      1) item='yeast,tins' ;;
      2) item='salt,boxes' ;;
      *) item='oil,bottles' ;;
    esac
    printf '2026-09-%02d,%s,%d\n' "$(((i % 28) + 1))" "$item" "$((i + $1))"
    i=$((i + 1))
  done
}

printf '%s\n' 'The yard book.' > README.md
commit 'book: start the yard book'

mkdir yard
printf '%s\n' 'The yard opens at five.' > yard/open.md
printf '%s\n' 'The gate is locked at nine.' > yard/gate.md
commit 'yard: opening and locking'

mkdir bakery
printf '%s\n' 'The ovens are lit at four.' > bakery/ovens.md
printf '%s\n' 'The flour comes on Tuesday.' > bakery/flour.md
commit 'bakery: ovens and flour'

stock 0 > bakery/stock.csv
commit 'bakery: the stock list'

printf '%s\n' 'The compost goes out on Thursday.' >> yard/open.md
commit 'yard: note the compost day'

printf '%s\n' 'The second oven is lit at six.' >> bakery/ovens.md
stock 3 > bakery/stock.csv
commit 'bakery: the second oven and this week of stock'

printf '%s\n' 'The hose is on the south wall.' >> yard/gate.md
commit 'yard: note the hose'

cd "$PART_DIR"
git clone -q --bare src yard.git
git -C yard.git config set uploadpack.allowFilter true
git clone -q --bare src plain.git
