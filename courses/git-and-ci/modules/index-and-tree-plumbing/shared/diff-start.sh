#!/bin/sh
# Builds a repository whose two commits differ in every way the raw diff
# format has a letter for, and whose index and working tree each hold one
# further change.
# DIFF_DIR - where to build it
set -e

D="${DIFF_DIR:?DIFF_DIR is required}"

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

printf 'The yard opens at five.\n' > hours.md
printf 'Old notes.\n' > notes.md
printf '#!/bin/sh\necho "the yard is open"\n' > open.sh
mkdir -p yard/bakery yard/mill
printf 'Bread at six.\n' > yard/bakery/bread.md
printf 'Cakes on Friday.\n' > yard/bakery/cakes.md
printf 'The mill runs on Tuesday.\n' > yard/mill/wheels.md
git add .
c '2026-09-01T07:00:00+00:00' 'book: the opening page'

printf 'The yard opens at four.\n' > hours.md
rm notes.md
chmod 755 open.sh
git mv yard/bakery/cakes.md yard/bakery/pastries.md
printf 'Stones from the quarry.\n' > yard/mill/stones.md
git add -A
c '2026-09-02T07:00:00+00:00' 'book: an earlier opening'

printf 'Bread at six, rolls at seven.\n' > yard/bakery/bread.md
git add yard/bakery/bread.md

printf 'The mill runs on Tuesday and Thursday.\n' > yard/mill/wheels.md
