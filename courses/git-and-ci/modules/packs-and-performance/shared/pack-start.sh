#!/bin/sh
# Builds a repository whose objects are worth packing: one ledger file rewritten
# twelve times so its blobs are nearly identical, plus a few small files, all
# repacked into a single pack with a fixed set of object names.
# PACK_DIR - where to build it
set -e

D="${PACK_DIR:?PACK_DIR is required}"

if [ -d "$D" ]; then
  exit 0
fi

mkdir -p "$D"
cd "$D"

git init -q -b main book
cd book
git config set --local user.name "Day Baker"
git config set --local user.email day@yard.example

c() {
  GIT_AUTHOR_DATE="$1" GIT_COMMITTER_DATE="$1" git commit -q -m "$2"
}

printf 'The yard ledger\n===============\n' > ledger.md
git add ledger.md
c '2026-09-01T07:00:00+00:00' 'ledger: open the book'

i=1
while [ "$i" -le 11 ]; do
  printf 'day %02d: sourdough, rye, spelt, barley and a sack of oats\n' "$i" >> ledger.md
  git add ledger.md
  c "2026-09-$(printf '%02d' $((i + 1)))T07:00:00+00:00" "ledger: day $i"
  i=$((i + 1))
done

printf 'The mill runs on Tuesday.\n' > mill.md
git add mill.md
c '2026-09-14T07:00:00+00:00' 'book: the mill'

git repack -adq
