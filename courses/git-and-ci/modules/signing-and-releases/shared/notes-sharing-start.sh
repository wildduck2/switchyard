# Three repositories: a bare one standing in for the server, and two people working against it.
# NSHARE_DIR is the learner's working folder. It holds server.git, a bare repository with three
# commits on main and one note already pushed to it; book, Day's repository, which made that note;
# and desk, Night's clone, made after the note reached the server.
# desk is an ordinary clone and therefore has no notes at all, which is the first thing the lesson
# looks at.
# Both working repositories point at the server by the relative path ../server.git, so nothing
# here goes near a network.
# Every commit has a fixed date, identity and content, so every hash is the same for everybody.
# An existing working folder is left alone, so pressing the setup button twice cannot rebuild a
# repository under a solution.
set -eu
: "${NSHARE_DIR:=/home/learner/lab/signing-and-releases/sharing}"
if [ -d "$NSHARE_DIR" ]; then
  exit 0
fi

mkdir -p "$NSHARE_DIR"
cd "$NSHARE_DIR"

git init -q --bare -b main server.git
git init -q -b main book
cd "$NSHARE_DIR/book"
git config set --local user.name 'Day Baker'
git config set --local user.email day@yard.example

say() {
  printf '%s\n' "$3" >> "$2"
  git add "$2"
  GIT_AUTHOR_DATE="2026-09-$1T07:00:00+00:00" GIT_COMMITTER_DATE="2026-09-$1T07:00:00+00:00" \
    git commit -q -m "$4"
}

say 20 yard.md 'The yard opens at five.'       'yard: start the book'
say 21 yard.md 'The gate is locked at nine.'   'yard: note the gate'
say 22 jam.md  'The jam stall opens at six.'   'stall: add the jam stall'

git remote add origin ../server.git
git push -q -u origin main
git notes add -m 'Reviewed by Day Baker.' HEAD
git push -q origin refs/notes/commits

cd "$NSHARE_DIR"
git clone -q server.git desk
cd "$NSHARE_DIR/desk"
git remote set-url origin ../server.git
git config set --local user.name 'Night Baker'
git config set --local user.email night@yard.example
