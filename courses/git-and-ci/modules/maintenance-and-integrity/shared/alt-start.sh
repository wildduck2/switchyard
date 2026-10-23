#!/bin/sh
# Builds a donor repository for other repositories to borrow objects from, and
# an upstream copy one commit ahead of it to clone over file:// so that the
# transfer really negotiates instead of hardlinking.
# ALT_DIR - where to build it
set -e
D="${ALT_DIR:?ALT_DIR is required}"
if [ -d "$D" ]; then exit 0; fi
mkdir -p "$D"; cd "$D"
git init -q -b main donor
cd donor
git config set --local user.name "Day Baker"
git config set --local user.email day@yard.example
c() { GIT_AUTHOR_DATE="$1" GIT_COMMITTER_DATE="$1" git commit -q -m "$2"; }
printf 'The yard ledger\n' > ledger.md
printf 'The mill\n' > mill.md
git add .
c '2026-09-01T07:00:00+00:00' 'yard: open the books'
i=1
while [ "$i" -le 9 ]; do
  if [ $((i % 2)) -eq 0 ]; then f=ledger.md; else f=mill.md; fi
  printf 'entry %02d\n' "$i" >> "$f"
  git add "$f"
  c "2026-09-$(printf '%02d' $((i + 1)))T07:00:00+00:00" "yard: entry $i"
  i=$((i + 1))
done
git checkout -q -b spare
printf 'a spare line\n' >> mill.md
git add mill.md
c '2026-09-12T07:00:00+00:00' 'yard: the spare branch'
git checkout -q main
git repack -adq
cd "$D"
git clone -q donor upstream
cd upstream
git config set --local user.name "Day Baker"
git config set --local user.email day@yard.example
printf 'upstream only\n' >> ledger.md
git add ledger.md
GIT_AUTHOR_DATE='2026-09-13T07:00:00+00:00' GIT_COMMITTER_DATE='2026-09-13T07:00:00+00:00' \
  git commit -q -m 'yard: an upstream entry'
