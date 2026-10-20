#!/bin/sh
# Builds a repository that gives every maintenance task something to do: two
# packs, a dozen loose objects left over from the newest commits, loose refs and
# no commit-graph or multi-pack-index.
# MAINT_DIR - where to build it
set -e
D="${MAINT_DIR:?MAINT_DIR is required}"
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
while [ "$i" -le 11 ]; do
  if [ $((i % 2)) -eq 0 ]; then f=ledger.md; else f=mill.md; fi
  printf 'entry %02d\n' "$i" >> "$f"
  git add "$f"
  c "2026-09-$(printf '%02d' $((i + 1)))T07:00:00+00:00" "yard: entry $i"
  i=$((i + 1))
done
git branch oven main~2
git branch yard-keep main~5
git rev-list --objects main~8 | git pack-objects --delta-base-offset .git/objects/pack/pack > /dev/null
git rev-list --objects main~4 '^main~8' | git pack-objects --delta-base-offset .git/objects/pack/pack > /dev/null
git prune-packed
