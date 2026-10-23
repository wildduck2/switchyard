#!/bin/sh
# Builds a repository with enough refs to report on: three branches, a
# lightweight tag, two annotated tags and a remote-tracking ref.
# REFS_DIR - where to build it
set -e

D="${REFS_DIR:?REFS_DIR is required}"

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

printf 'The yard opens at four.\n' > hours.md
git add hours.md
c '2026-09-02T07:00:00+00:00' 'book: an earlier opening'

printf 'The mill runs on Tuesday.\n' > mill.md
git add mill.md
c '2026-09-03T07:00:00+00:00' 'book: the mill'

git branch release/1.0 HEAD~1

git switch -q -c feature/bakery HEAD~1
printf 'Cakes on Friday.\n' > cakes.md
git add cakes.md
c '2026-09-04T07:00:00+00:00' 'bakery: cakes on friday'
git switch -q main

git tag v1 HEAD~2
GIT_COMMITTER_DATE='2026-09-05T07:00:00+00:00' git tag -a v2 -m 'the second season' HEAD~1
GIT_COMMITTER_DATE='2026-09-06T07:00:00+00:00' git tag -a v2.1 -m 'the mill arrives' HEAD

git update-ref refs/remotes/origin/main HEAD~1
git config set --local remote.origin.url ../origin.git
git config set --local remote.origin.fetch '+refs/heads/*:refs/remotes/origin/*'
git config set --local branch.main.remote origin
git config set --local branch.main.merge refs/heads/main
