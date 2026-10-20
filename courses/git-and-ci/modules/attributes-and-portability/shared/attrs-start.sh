# A repository whose attributes come from four places at once, so the order they are consulted in
# can be read off a single command.
# ATTRS_DIR is the learner's working folder. It holds book, a repository with a .gitattributes at
# the top, a second one in notes, and a third set of rules in .git/info/attributes, which is the
# one place rules can live that is not part of the repository's content. Beside book is
# account-attrs, a file in the shape of the one core.attributesFile points at; nothing configures
# it, so a lesson can turn it on for one command and see what it adds.
# The files are small and the commits dated, so every hash and every answer is the same for
# everybody.
# An existing working folder is left alone, so pressing the setup button twice cannot rebuild a
# repository under a solution.
set -eu
: "${ATTRS_DIR:=/home/learner/lab/attributes-and-portability/resolution}"
if [ -d "$ATTRS_DIR" ]; then
  exit 0
fi

mkdir -p "$ATTRS_DIR"
cd "$ATTRS_DIR"

cat > account-attrs <<'GLOBAL'
# The shape of a personal attributes file: rules that follow you between repositories.
*.md    spellcheck
*.txt   text
GLOBAL

git init -q -b main book
cd "$ATTRS_DIR/book"
git config set --local user.name 'Day Baker'
git config set --local user.email day@yard.example
mkdir -p notes data images

printf 'The yard opens at five.\nThe gate is locked at nine.\n' > yard.md
printf 'Deck oven: 40 minutes\n' > notes/oven.md
printf 'Rack oven: 25 minutes\n' > notes/rack.md
printf 'stall,price\napples,2\n' > data/prices.csv
printf 'PNG-not-really\n' > images/logo.png

cat > .gitattributes <<'ROOT'
*               text=auto
*.md            diff=markdown
*.csv           diff=csv merge=union
*.png           binary
[attr]recipe    diff=markdown merge=union
notes/*.md      recipe
ROOT

cat > notes/.gitattributes <<'NOTES'
*.md        diff=notes
oven.md     !diff
NOTES

mkdir -p .git/info
printf '*.csv diff=table\n' > .git/info/attributes

git add -A
GIT_AUTHOR_DATE='2026-09-20T07:00:00+00:00' GIT_COMMITTER_DATE='2026-09-20T07:00:00+00:00' \
  git commit -q -m 'Start the yard book'
