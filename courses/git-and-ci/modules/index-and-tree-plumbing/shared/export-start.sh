#!/bin/sh
# Builds a nested repository with two commits, and - at the conflict stage -
# a merge left unresolved so one path has three stages to export.
# EXPORT_DIR    - where to build it
# EXPORT_STAGE  - plain (default) or conflict
set -e

D="${EXPORT_DIR:?EXPORT_DIR is required}"
S="${EXPORT_STAGE:-plain}"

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
mkdir -p yard/bakery yard/mill
printf 'Bread at six.\n' > yard/bakery/bread.md
printf 'Cakes on Friday.\n' > yard/bakery/cakes.md
printf 'The mill runs on Tuesday.\n' > yard/mill/wheels.md
git add .
c '2026-09-01T07:00:00+00:00' 'book: the opening page'

printf 'The yard opens at four.\n' > hours.md
git add hours.md
c '2026-09-02T07:00:00+00:00' 'book: an earlier opening'

if [ "$S" = "conflict" ]; then
  git switch -q -c winter
  printf 'The yard opens at six in winter.\n' > hours.md
  git add hours.md
  c '2026-09-03T07:00:00+00:00' 'book: winter hours'

  git switch -q main
  printf 'The yard opens at four in summer.\n' > hours.md
  git add hours.md
  c '2026-09-04T07:00:00+00:00' 'book: summer hours'

  git merge winter > /dev/null 2>&1 || true
fi
