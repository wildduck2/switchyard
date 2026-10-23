# One repository in three shapes, so that discovery has something to discover.
# LAYOUT_DIR is the learner's working folder. It holds book, an ordinary repository with two
# commits and a subdirectory, and yard.git, a bare clone of it.
# The lesson adds a linked worktree to book itself, so the setup leaves room for one.
# Every commit has a fixed identity and date, so the object names are the same for everybody.
# Nothing here goes near a network: the bare repository is cloned from a path.
# An existing working folder is left alone, so pressing the setup button twice cannot rebuild a
# repository under a solution.
set -eu
: "${LAYOUT_DIR:=/home/learner/lab/git-internals/layout}"
if [ -d "$LAYOUT_DIR" ]; then
  exit 0
fi

mkdir -p "$LAYOUT_DIR"
cd "$LAYOUT_DIR"

git init -q -b main book
cd "$LAYOUT_DIR/book"
git config set --local user.name 'Day Baker'
git config set --local user.email day@yard.example

printf '%s\n' 'The yard opens at five.' > hours.md
mkdir bakery
printf '%s\n' 'Bread at six.' > bakery/rota.md
git add hours.md bakery/rota.md
GIT_AUTHOR_DATE='2026-09-01T07:00:00+00:00' GIT_COMMITTER_DATE='2026-09-01T07:00:00+00:00' \
  git commit -q -m 'book: the opening page'

printf '%s\n' 'The yard opens at five.' 'The gate is locked at nine.' > hours.md
git add hours.md
GIT_AUTHOR_DATE='2026-09-02T07:00:00+00:00' GIT_COMMITTER_DATE='2026-09-02T07:00:00+00:00' \
  git commit -q -m 'book: the gate'

cd "$LAYOUT_DIR"
git clone -q --bare book yard.git
