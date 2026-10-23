#!/bin/sh
# A repository with a nested directory layout, for building and reading trees.
# TREE_DIR - where to build it
set -e

D="${TREE_DIR:?TREE_DIR is required}"

if [ -d "$D" ]; then
  exit 0
fi

mkdir -p "$D"
cd "$D"

git init -q -b main book
cd book
git config set --local user.name "Day Baker"
git config set --local user.email day@yard.example

printf 'The yard opens at five.\n' > hours.md
mkdir -p yard/bakery yard/mill
printf 'Bread at six.\n' > yard/bakery/bread.md
printf 'Cakes on Friday.\n' > yard/bakery/cakes.md
printf 'The mill runs on Tuesday.\n' > yard/mill/wheels.md
git add .
GIT_AUTHOR_DATE='2026-09-01T07:00:00+00:00' GIT_COMMITTER_DATE='2026-09-01T07:00:00+00:00' \
  git commit -q -m 'book: the opening page'
