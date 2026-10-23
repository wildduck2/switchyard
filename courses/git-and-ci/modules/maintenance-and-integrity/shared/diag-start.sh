#!/bin/sh
# Builds a small repository that is deliberately awkward to share: an enabled
# hook, an identity in its local config and a remote URL with a password in it.
# DIAG_DIR - where to build it
set -e
D="${DIAG_DIR:?DIAG_DIR is required}"
if [ -d "$D" ]; then exit 0; fi
mkdir -p "$D"; cd "$D"
git init -q -b main yard
cd yard
git config set --local user.name "Day Baker"
git config set --local user.email day@yard.example
git remote add origin "https://day:labpass@git.example.com/yard.git"
mkdir -p notes
printf 'The yard ledger\n' > ledger.md
printf 'The mill\n' > mill.md
printf 'Notes on the oven\n' > notes/book.md
git add .
GIT_AUTHOR_DATE='2026-09-01T07:00:00+00:00' GIT_COMMITTER_DATE='2026-09-01T07:00:00+00:00' \
  git commit -q -m 'yard: open the books'
i=1
while [ "$i" -le 5 ]; do
  printf 'entry %02d\n' "$i" >> ledger.md
  git add ledger.md
  GIT_AUTHOR_DATE="2026-09-0$((i + 1))T07:00:00+00:00" \
    GIT_COMMITTER_DATE="2026-09-0$((i + 1))T07:00:00+00:00" \
    git commit -q -m "yard: entry $i"
  i=$((i + 1))
done
cp .git/hooks/pre-commit.sample .git/hooks/pre-commit
chmod +x .git/hooks/pre-commit
