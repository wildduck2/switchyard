# A bare server that allows filtering, with eight commits on main, one of them adding a file large
# enough to be told apart by size, and a clone taken the ordinary way for comparison.
# FILTER_DIR is the working folder; srv.git is the server and full is the complete clone.
set -eu
: "${FILTER_DIR:=/home/learner/lab/protocols-and-negotiation/filters}"
if [ -d "$FILTER_DIR" ]; then
  exit 0
fi
mkdir -p "$FILTER_DIR"
cd "$FILTER_DIR"
export GIT_AUTHOR_NAME=Yard GIT_AUTHOR_EMAIL=yard@example.invalid
export GIT_COMMITTER_NAME=Yard GIT_COMMITTER_EMAIL=yard@example.invalid
git init -q -b main --bare srv.git
# a server that refuses filtering answers a partial fetch with an error, so the lesson can show
# both; this one allows it
git -C srv.git config set uploadpack.allowFilter true
git init -q -b main seed
cd seed
n=1
while [ "$n" -le 8 ]; do
  printf 'entry %s\n' "$n" > "entry$n.md"
  git add "entry$n.md"
  GIT_AUTHOR_DATE="2026-09-0${n}T07:00:00+00:00" GIT_COMMITTER_DATE="2026-09-0${n}T07:00:00+00:00" \
    git commit -q -m "yard: entry $n"
  n=$((n + 1))
done
# one file of a few hundred bytes, so that a size filter has something to cut
n=1
while [ "$n" -le 20 ]; do
  printf 'the yard ledger, line %s\n' "$n" >> ledger.md
  n=$((n + 1))
done
git add ledger.md
GIT_AUTHOR_DATE="2026-09-09T07:00:00+00:00" GIT_COMMITTER_DATE="2026-09-09T07:00:00+00:00" \
  git commit -q -m "yard: the ledger"
git push -q ../srv.git main
cd "$FILTER_DIR"
rm -rf seed
git clone -q srv.git full
