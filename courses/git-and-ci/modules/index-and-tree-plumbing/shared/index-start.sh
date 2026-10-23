#!/bin/sh
# Builds a repository whose index has something to show: a symlink, an
# executable, a subdirectory, and - at the conflict stage - three stages
# of one path.
# INDEX_DIR    - where to build it
# INDEX_STAGE  - base (default) or conflict
set -e

D="${INDEX_DIR:?INDEX_DIR is required}"
S="${INDEX_STAGE:-base}"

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
printf '#!/bin/sh\necho "the yard is open"\n' > open.sh
chmod 755 open.sh
ln -s hours.md today
mkdir bakery mill
printf 'Bread at six.\n' > bakery/bread.md
printf 'Cakes on Friday.\n' > bakery/cakes.md
printf 'The mill runs on Tuesday.\n' > mill/wheels.md
git add .
c '2026-09-01T07:00:00+00:00' 'book: the opening page'

if [ "$S" = "conflict" ]; then
  git switch -q -c night
  printf 'The yard opens at four in summer.\n' > hours.md
  git add hours.md
  c '2026-09-02T07:00:00+00:00' 'night: an earlier start'

  git switch -q main
  printf 'The yard opens at six in winter.\n' > hours.md
  git add hours.md
  c '2026-09-03T07:00:00+00:00' 'book: a later start'

  git merge night > /dev/null 2>&1 || true
fi
