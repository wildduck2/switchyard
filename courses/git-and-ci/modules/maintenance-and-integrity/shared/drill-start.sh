#!/bin/sh
# Builds a repository that has been left in a state worth triaging: everything
# loose, two commits reset away and held only by the reflog, and two blobs
# written by hand that nothing refers to.
# DRILL_DIR - where to build it
set -e
D="${DRILL_DIR:?DRILL_DIR is required}"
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
while [ "$i" -le 7 ]; do
  if [ $((i % 2)) -eq 0 ]; then f=ledger.md; else f=mill.md; fi
  printf 'entry %02d\n' "$i" >> "$f"
  git add "$f"
  c "2026-09-$(printf '%02d' $((i + 1)))T07:00:00+00:00" "yard: entry $i"
  i=$((i + 1))
done
printf 'the oven rebuild plan\n' > oven.md
git add oven.md
c '2026-09-10T07:00:00+00:00' 'yard: the oven rebuild plan'
printf 'more of the plan\n' >> oven.md
git add oven.md
c '2026-09-11T07:00:00+00:00' 'yard: more of the plan'
git reset -q --hard HEAD~2
printf 'scratch\n' | git hash-object -w --stdin > /dev/null
printf 'more scratch\n' | git hash-object -w --stdin > /dev/null
