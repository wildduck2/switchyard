#!/bin/sh
# Builds a repository with a local origin to fetch from and a branch that
# conflicts with main, so the pseudorefs can be created one at a time.
# PSEUDO_DIR - where to build it
set -e

D="${PSEUDO_DIR:?PSEUDO_DIR is required}"

if [ -d "$D" ]; then
  exit 0
fi

mkdir -p "$D"
cd "$D"

git init -q --bare origin.git

git init -q -b main seed
cd seed
git config set --local user.name "Day Baker"
git config set --local user.email day@yard.example
c() {
  GIT_AUTHOR_DATE="$1" GIT_COMMITTER_DATE="$1" git commit -q -m "$2"
}
printf 'The yard opens at five.\n' > hours.md
git add hours.md
c '2026-09-01T07:00:00+00:00' 'book: the opening page'
printf 'The yard opens at four.\n' > hours.md
git add hours.md
c '2026-09-02T07:00:00+00:00' 'book: an earlier opening'
printf 'The mill runs on Tuesday.\n' > mill.md
git add mill.md
c '2026-09-03T07:00:00+00:00' 'book: the mill'
git push -q ../origin.git main

cd "$D"
git init -q -b main book
cd book
git config set --local user.name "Day Baker"
git config set --local user.email day@yard.example
git remote add origin ../origin.git
git fetch -q origin main
git reset -q --hard FETCH_HEAD
git switch -q -c night
printf 'The yard opens at three.\n' > hours.md
git add hours.md
GIT_AUTHOR_DATE='2026-09-04T07:00:00+00:00' GIT_COMMITTER_DATE='2026-09-04T07:00:00+00:00' git commit -q -m 'book: the night shift opens'
git switch -q main
printf 'The yard opens at six.\n' > hours.md
git add hours.md
GIT_AUTHOR_DATE='2026-09-05T07:00:00+00:00' GIT_COMMITTER_DATE='2026-09-05T07:00:00+00:00' git commit -q -m 'book: a later opening'
rm -f .git/FETCH_HEAD .git/ORIG_HEAD

cd "$D/seed"
printf 'The gate is painted.\n' > gate.md
git add gate.md
c '2026-09-06T07:00:00+00:00' 'book: the gate is painted'
git push -q ../origin.git main

cd "$D"
rm -rf seed
