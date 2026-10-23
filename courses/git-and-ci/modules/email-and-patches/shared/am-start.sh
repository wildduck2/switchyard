# A repository and four mailboxes somebody sent, for practising git am.
# AM_DIR is the learner's working folder. It holds book, a repository whose main branch has moved on
# since the patches were written, and supplied, four mailboxes in mbox format:
#   stalls.mbox   two patches that apply cleanly
#   series.mbox   the same two and a third that collides with what main did in the meantime
#   already.mbox  a patch whose change main already has
#   cold.mbox     one patch, written by a second person, with a body and a sign-off
# The tag start marks the tip of main as the lab was built, so any experiment can be undone with
# git reset --hard start. The branch the patches were made from is gone, but its objects are not,
# which is what lets git am --3way fall back to a merge. The commits have fixed dates, identities
# and content, so every hash is the same for everybody. An existing working folder is left alone,
# so pressing the setup button twice cannot rebuild a repository under a solution.
set -eu
: "${AM_DIR:=/home/learner/lab/email-and-patches/mailbox}"
if [ -d "$AM_DIR" ]; then
  exit 0
fi

mkdir -p "$AM_DIR/supplied"
cd "$AM_DIR"
git init -q -b main book
cd "$AM_DIR/book"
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

git switch -q -c work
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

git format-patch -q --stdout main..work~1 > "$AM_DIR/supplied/stalls.mbox"
git format-patch -q --stdout main..work > "$AM_DIR/supplied/series.mbox"

git switch -q main
printf 'Deck oven: 40 minutes\nRack oven: 25 minutes\nSteam: 3 seconds\n' > oven.md
GIT_AUTHOR_DATE='2026-09-24T07:00:00+00:00' GIT_COMMITTER_DATE='2026-09-24T07:00:00+00:00' \
  git commit -q -a -m 'Note the steam time'
git format-patch -q --stdout -1 main > "$AM_DIR/supplied/already.mbox"

sed -i '1s/five/six/' yard.md
GIT_AUTHOR_DATE='2026-09-25T07:00:00+00:00' GIT_COMMITTER_DATE='2026-09-25T07:00:00+00:00' \
  git commit -q -a -m 'Open the yard at six'

git switch -q -c extra
printf 'The cold store is checked at ten.\n' >> oven.md
GIT_AUTHOR_NAME='Night Baker' GIT_AUTHOR_EMAIL='night@yard.example' \
GIT_AUTHOR_DATE='2026-09-26T07:00:00+00:00' GIT_COMMITTER_DATE='2026-09-26T07:00:00+00:00' \
  git commit -q -a -m 'Check the cold store

The fitter asked for it in writing.

Signed-off-by: Night Baker <night@yard.example>'
git format-patch -q --stdout -1 extra > "$AM_DIR/supplied/cold.mbox"

git switch -q main
git branch -q -D work
git branch -q -D extra
git tag start
