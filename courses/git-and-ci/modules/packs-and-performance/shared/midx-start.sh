#!/bin/sh
# Builds a repository whose objects are spread over three packs: thirty commits
# on main, packed in three ranges of ten, with no loose objects left behind.
# MIDX_DIR - where to build it
set -e
D="${MIDX_DIR:?MIDX_DIR is required}"
if [ -d "$D" ]; then exit 0; fi
mkdir -p "$D"; cd "$D"
git init -q -b main yard
cd yard
git config set --local user.name "Day Baker"
git config set --local user.email day@yard.example
c() { GIT_AUTHOR_DATE="$1" GIT_COMMITTER_DATE="$1" git commit -q -m "$2"; }
printf 'The yard ledger\n' > ledger.md
printf 'The mill\n' > mill.md
git add .
c '2026-09-01T07:00:00+00:00' 'yard: open the books'
i=1
while [ "$i" -le 29 ]; do
  if [ $((i % 2)) -eq 0 ]; then f=ledger.md; else f=mill.md; fi
  printf 'entry %02d\n' "$i" >> "$f"
  git add "$f"
  c "2026-09-$(printf '%02d' $((i + 1)))T07:00:00+00:00" "yard: entry $i"
  i=$((i + 1))
done
git rev-list --objects main~20 | git pack-objects --delta-base-offset .git/objects/pack/pack > /dev/null
git rev-list --objects main~10 '^main~20' | git pack-objects --delta-base-offset .git/objects/pack/pack > /dev/null
git rev-list --objects main '^main~10' | git pack-objects --delta-base-offset .git/objects/pack/pack > /dev/null
git prune-packed
