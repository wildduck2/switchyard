# A repository, a bare copy of it and a plain directory, for taking Git apart with environment
# variables.
# ENV_DIR is the learner's working folder. book is an ordinary repository with two commits and a
# notes subdirectory; store.git is a bare copy of it, with no working tree at all; and elsewhere
# is a plain directory that is not inside any repository, so the commands that look for one have
# somewhere to fail.
# An existing working folder is left alone, so pressing the setup button twice cannot rebuild a
# repository under a solution.
set -eu
: "${ENV_DIR:=/home/learner/lab/configuration-and-credentials/environment}"
if [ -d "$ENV_DIR" ]; then
  exit 0
fi

mkdir -p "$ENV_DIR/elsewhere"
printf 'Nothing here is under version control.\n' > "$ENV_DIR/elsewhere/loose.md"

git init -q -b main "$ENV_DIR/book"
cd "$ENV_DIR/book"
git config set --local user.name 'Day Baker'
git config set --local user.email day@yard.example

printf '%s\n' \
  'The yard opens at five.' \
  'The gate is locked at nine.' \
  > yard.md
git add yard.md
GIT_AUTHOR_DATE='2026-09-20T07:00:00+00:00' GIT_COMMITTER_DATE='2026-09-20T07:00:00+00:00' \
  git commit -q -m 'Start the yard book'

mkdir -p notes
printf 'The oven needs an hour.\n' > notes/oven.md
git add notes/oven.md
GIT_AUTHOR_DATE='2026-09-21T07:00:00+00:00' GIT_COMMITTER_DATE='2026-09-21T07:00:00+00:00' \
  git commit -q -m 'Write down the oven time'

git clone -q --bare "$ENV_DIR/book" "$ENV_DIR/store.git"
