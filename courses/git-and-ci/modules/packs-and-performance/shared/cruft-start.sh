#!/bin/sh
# Builds a repository that holds unreachable objects inside its pack: five
# commits on main, two more on a branch, one amended commit, everything packed
# while it was still reachable, and then the branch deleted.
# CRUFT_DIR - where to build it
set -e
D="${CRUFT_DIR:?CRUFT_DIR is required}"
if [ -d "$D" ]; then exit 0; fi
mkdir -p "$D"; cd "$D"
git init -q -b main yard
cd yard
git config set --local user.name "Day Baker"
git config set --local user.email day@yard.example
c() { GIT_AUTHOR_DATE="$1" GIT_COMMITTER_DATE="$1" git commit -q -m "$2"; }
printf 'The yard ledger\n===============\n' > ledger.md
git add ledger.md
c '2026-09-01T07:00:00+00:00' 'ledger: open the book'
i=1
while [ "$i" -le 4 ]; do
  printf 'day %02d: sourdough, rye and a sack of oats\n' "$i" >> ledger.md
  git add ledger.md
  c "2026-09-$(printf '%02d' $((i + 1)))T07:00:00+00:00" "ledger: day $i"
  i=$((i + 1))
done
git switch -q -c draft
printf 'A draft note that never lands.\n' > draft.md
git add draft.md
c '2026-09-06T07:00:00+00:00' 'draft: a note'
printf 'A second draft line.\n' >> draft.md
git add draft.md
c '2026-09-07T07:00:00+00:00' 'draft: another note'
git switch -q main
printf 'The mill runs on Tuesday.\n' > mill.md
git add mill.md
c '2026-09-08T07:00:00+00:00' 'book: the mill'
printf 'The mill runs on Tuesday and Friday.\n' > mill.md
git add mill.md
GIT_AUTHOR_DATE='2026-09-08T07:00:00+00:00' GIT_COMMITTER_DATE='2026-09-09T07:00:00+00:00' \
  git commit -q --amend -m 'book: the mill'
git repack -adq
git branch -D draft > /dev/null
git reflog expire --expire=all --all
rm -f .git/logs/HEAD
