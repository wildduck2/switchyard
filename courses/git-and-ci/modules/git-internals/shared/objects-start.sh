# A repository small enough to hold every object in your head at once.
# OBJ_DIR is the learner's working folder. It holds book, a repository with two commits over three
# files in two directories, an annotated tag and a lightweight tag, and a scratch folder for the
# objects the lesson writes by hand.
# Everything about the two commits is fixed — the identity, both dates, the content — so every
# object name in the lesson is the one you will see on your own screen.
# Nothing here goes near a network, and nothing outside the working folder is touched.
# An existing working folder is left alone, so pressing the setup button twice cannot rebuild a
# repository under a solution.
set -eu
: "${OBJ_DIR:=/home/learner/lab/git-internals/objects}"
if [ -d "$OBJ_DIR" ]; then
  exit 0
fi

mkdir -p "$OBJ_DIR/scratch"
cd "$OBJ_DIR"

git init -q -b main book
cd "$OBJ_DIR/book"
git config set --local user.name 'Day Baker'
git config set --local user.email day@yard.example

printf '%s\n' 'The yard opens at five.' > hours.md
mkdir bakery
printf '%s\n' 'Bread at six.' > bakery/rota.md
git add hours.md bakery/rota.md
GIT_AUTHOR_DATE='2026-09-01T07:00:00+00:00' GIT_COMMITTER_DATE='2026-09-01T07:00:00+00:00' \
  git commit -q -m 'book: the opening page'

GIT_COMMITTER_DATE='2026-09-01T07:00:00+00:00' \
  git tag -a v1 -m 'the first season'

printf '%s\n' 'The yard opens at five.' 'The gate is locked at nine.' > hours.md
mkdir mill
printf '%s\n' 'The mill grinds at seven.' > mill/notes.md
git add hours.md mill/notes.md
GIT_AUTHOR_DATE='2026-09-02T07:00:00+00:00' GIT_COMMITTER_DATE='2026-09-02T07:00:00+00:00' \
  git commit -q -m 'book: the gate and the mill'

git tag season-one
