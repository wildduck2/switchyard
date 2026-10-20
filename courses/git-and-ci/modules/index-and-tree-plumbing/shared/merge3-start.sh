#!/bin/sh
# Builds a repository with two diverged branches whose differences cover
# every case a three-way merge has to handle: one side only, both sides in
# different places, both sides in the same place, and an addition.
# MERGE3_DIR - where to build it
set -e

D="${MERGE3_DIR:?MERGE3_DIR is required}"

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

printf 'The yard opens at five.\nThe bakery opens at six.\nThe mill opens at seven.\n' > hours.md
printf 'The gate is painted green.\n' > gate.md
printf 'Old notes.\n' > notes.md
git add .
c '2026-09-01T07:00:00+00:00' 'book: the opening page'

git switch -q -c night
printf 'The yard opens at five.\nThe bakery opens at six.\nThe mill opens at eight.\n' > hours.md
printf 'The gate is painted red.\n' > gate.md
printf 'New notes.\n' > notes.md
git add .
c '2026-09-02T07:00:00+00:00' 'night: a later mill, a red gate, new notes'

git switch -q main
printf 'The yard opens at four.\nThe bakery opens at six.\nThe mill opens at seven.\n' > hours.md
printf 'The gate is painted blue.\n' > gate.md
mkdir -p bakery
printf 'Cakes on Friday.\n' > bakery/cakes.md
git add .
c '2026-09-03T07:00:00+00:00' 'book: an earlier yard, a blue gate, cakes'
