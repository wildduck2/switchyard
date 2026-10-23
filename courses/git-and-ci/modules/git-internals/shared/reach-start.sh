#!/bin/sh
# Builds a repository with reachable, unreachable and dangling objects in it.
# REACH_DIR  - where to build it
set -e

D="${REACH_DIR:?REACH_DIR is required}"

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
git add hours.md
c '2026-09-01T07:00:00+00:00' 'book: the opening page'

printf 'Bread at six.\n' > bakery.md
git add bakery.md
c '2026-09-02T07:00:00+00:00' 'book: the bakery'

printf 'The mill runs on Tuesday.\n' > mill.md
git add mill.md
c '2026-09-03T07:00:00+00:00' 'book: the mill'

git switch -q -c season-one
printf 'Autumn: apples.\n' > season.md
git add season.md
c '2026-09-04T07:00:00+00:00' 'season: autumn'

printf 'Autumn: apples.\nWinter: bread and soup.\n' > season.md
git add season.md
c '2026-09-05T07:00:00+00:00' 'season: winter'

git switch -q main

GIT_COMMITTER_DATE='2026-09-06T07:00:00+00:00' git tag -a v1 -m 'the first season' main

printf 'Closed on Sunday.\n' > sunday.md
git add sunday.md
c '2026-09-07T07:00:00+00:00' 'book: closed on Sunday'
git reset -q --hard HEAD~1

printf 'Delivery at four.\n' | git hash-object -w --stdin > /dev/null
