# A three-commit topic branch and a bare repository to call upstream, for practising git format-patch.
# SERIES_DIR is the learner's working folder. It holds origin.git, a bare repository standing in for
# the project's shared history, and book, a clone of it whose branch series holds three commits that
# main does not: one that adds a file, one written by a second person with a body and a sign-off, and
# one that changes an existing line. main is two commits long and tracks origin/main; series tracks
# nothing, so --base=auto has nothing to work from until somebody says what the branch is based on.
# The commits have fixed dates, identities and content, so every hash is the same for everybody. An
# existing working folder is left alone, so pressing the setup button twice cannot rebuild a
# repository under a solution.
set -eu
: "${SERIES_DIR:=/home/learner/lab/email-and-patches/series}"
if [ -d "$SERIES_DIR" ]; then
  exit 0
fi

mkdir -p "$SERIES_DIR"
cd "$SERIES_DIR"
git init -q --bare -b main origin.git
git init -q -b main book
cd "$SERIES_DIR/book"
git config set --local user.name 'Day Baker'
git config set --local user.email day@yard.example

printf '%s\n' \
  'The yard opens at five.' \
  'The gate is locked at nine.' \
  'The compost goes out on Thursday.' \
  > yard.md
printf 'Deck oven: 40 minutes\nRack oven: 25 minutes\n' > oven.md
git add .
GIT_AUTHOR_DATE='2026-09-20T07:00:00+00:00' GIT_COMMITTER_DATE='2026-09-20T07:00:00+00:00' \
  git commit -q -m 'Start the yard book'

printf 'Deck oven: 40 minutes\nRack oven: 25 minutes\nSteam: 3 seconds\n' > oven.md
GIT_AUTHOR_DATE='2026-09-20T08:00:00+00:00' GIT_COMMITTER_DATE='2026-09-20T08:00:00+00:00' \
  git commit -q -a -m 'Note the steam time'

git remote add origin ../origin.git
git push -q -u origin main

git switch -q -c series
printf 'Stall 1: bread\nStall 2: jam\n' > stalls.md
git add stalls.md
GIT_AUTHOR_DATE='2026-09-21T07:00:00+00:00' GIT_COMMITTER_DATE='2026-09-21T07:00:00+00:00' \
  git commit -q -m 'Add the stall list'

printf 'Stall 3: cheese\n' >> stalls.md
GIT_AUTHOR_NAME='Night Baker' GIT_AUTHOR_EMAIL='night@yard.example' \
GIT_AUTHOR_DATE='2026-09-22T07:00:00+00:00' GIT_COMMITTER_DATE='2026-09-22T07:00:00+00:00' \
  git commit -q -a -m 'Add the cheese stall

The cheesemonger asked for a corner near the door.

Signed-off-by: Night Baker <night@yard.example>'

sed -i '1s/five/half past four/' yard.md
GIT_AUTHOR_DATE='2026-09-23T07:00:00+00:00' GIT_COMMITTER_DATE='2026-09-23T07:00:00+00:00' \
  git commit -q -a -m 'Open the yard earlier'
