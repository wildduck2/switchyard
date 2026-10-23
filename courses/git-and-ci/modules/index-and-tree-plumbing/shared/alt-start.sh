#!/bin/sh
# A two-commit repository to build alternate indexes against.
# ALT_DIR - where to build it
set -e

D="${ALT_DIR:?ALT_DIR is required}"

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
mkdir bakery
printf 'Bread at six.\n' > bakery/bread.md
git add hours.md bakery/bread.md
c '2026-09-01T07:00:00+00:00' 'book: the opening page'

printf 'The yard opens at five, closes at nine.\n' > hours.md
mkdir mill
printf 'The mill runs on Tuesday.\n' > mill/wheels.md
git add hours.md mill/wheels.md
c '2026-09-02T07:00:00+00:00' 'book: the mill, and a closing time'
