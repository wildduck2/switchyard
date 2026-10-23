#!/bin/sh
# Builds a repository whose reflogs have a known shape: three commits, a
# branch, a switch back, two resets and a hand-made branch, each at a fixed
# date so every reflog entry is reproducible.
# REFLOG_DIR - where to build it
set -e

D="${REFLOG_DIR:?REFLOG_DIR is required}"

if [ -d "$D" ]; then
  exit 0
fi

mkdir -p "$D"
cd "$D"

git init -q -b main book
cd book
git config set --local user.name "Day Baker"
git config set --local user.email day@yard.example

at() {
  d="$1"
  shift
  GIT_AUTHOR_DATE="$d" GIT_COMMITTER_DATE="$d" "$@"
}

printf 'The yard opens at five.\n' > hours.md
git add hours.md
at '2026-09-01T07:00:00+00:00' git commit -q -m 'book: the opening page'

printf 'The yard opens at four.\n' > hours.md
git add hours.md
at '2026-09-02T07:00:00+00:00' git commit -q -m 'book: an earlier opening'

printf 'The mill runs on Tuesday.\n' > mill.md
git add mill.md
at '2026-09-03T07:00:00+00:00' git commit -q -m 'book: the mill'

at '2026-09-04T07:00:00+00:00' git switch -q -c night
printf 'Cakes on Friday.\n' > cakes.md
git add cakes.md
at '2026-09-04T07:00:00+00:00' git commit -q -m 'bakery: cakes on friday'

at '2026-09-05T07:00:00+00:00' git switch -q main
at '2026-09-06T07:00:00+00:00' git reset -q --hard HEAD~2
at '2026-09-07T07:00:00+00:00' git reset -q --hard ORIG_HEAD
at '2026-09-08T07:00:00+00:00' git update-ref -m 'book: winter opens here' refs/heads/winter HEAD~1
