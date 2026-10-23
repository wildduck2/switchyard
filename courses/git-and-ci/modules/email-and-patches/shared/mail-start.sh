# A repository and three mailboxes, for taking mail apart with the plumbing under git am.
# MAIL_DIR is the learner's working folder. It holds book, a repository that the patches apply to,
# and supplied, three files:
#   series.mbox   two formatted patches, one after the other
#   reply.mbox    a reply with quoted text above a scissors line and a patch below it
#   noisy.mbox    a patch whose message carries comment lines, trailing spaces and blank runs
# The branch the patches were written on is gone; only the mail is left. The commits have fixed
# dates, identities and content, so every hash is the same for everybody. An existing working
# folder is left alone, so pressing the setup button twice cannot rebuild a repository under a
# solution.
set -eu
: "${MAIL_DIR:=/home/learner/lab/email-and-patches/parsing}"
if [ -d "$MAIL_DIR" ]; then
  exit 0
fi

mkdir -p "$MAIL_DIR/supplied"
cd "$MAIL_DIR"
git init -q -b main book
cd "$MAIL_DIR/book"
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
git format-patch -q --stdout main..work > "$MAIL_DIR/supplied/series.mbox"

git switch -q main
git switch -q -c cold
printf 'The cold store is checked at half past ten.\n' >> oven.md
GIT_AUTHOR_NAME='Night Baker' GIT_AUTHOR_EMAIL='night@yard.example' \
GIT_AUTHOR_DATE='2026-09-28T07:00:00+00:00' GIT_COMMITTER_DATE='2026-09-28T07:00:00+00:00' \
  git commit -q -a -m 'Check the cold store at half past ten

The fitter asked for it in writing.'
git format-patch -q --stdout -1 cold > "$MAIL_DIR/cold.part"

git switch -q main
git switch -q -c board
sed -i '3s/Thursday/Thursday, before eight/' yard.md
GIT_AUTHOR_DATE='2026-09-29T07:00:00+00:00' GIT_COMMITTER_DATE='2026-09-29T07:00:00+00:00' \
  git commit -q -a -m 'Say when the compost goes'
git format-patch -q --stdout -1 board > "$MAIL_DIR/board.part"

git switch -q main
git branch -q -D work
git branch -q -D cold
git branch -q -D board

cd "$MAIL_DIR"
{
  printf 'From night@yard.example Mon Sep 28 07:00:00 2026\n'
  printf 'From: Night Baker <night@yard.example>\n'
  printf 'Date: Mon, 28 Sep 2026 09:30:00 +0000\n'
  printf 'Subject: Re: [PATCH] Note the cold store\n'
  printf 'Message-ID: <reply-7@yard.example>\n'
  printf '\n'
  printf 'Thanks for writing it up. One change, then I am happy.\n'
  printf '\n'
  printf '> The cold store is checked at ten.\n'
  printf '\n'
  printf 'The fitter says half past ten, so here is the patch I would send.\n'
  printf '\n'
  printf -- '-- >8 --\n'
  sed -n '4,$p' cold.part
} > supplied/reply.mbox

{
  sed -n '1,4p' board.part
  printf '\n'
  printf '# Please enter the commit message for your changes. Lines starting\n'
  printf '# with %s#%s will be ignored, and an empty message aborts the commit.\n' "'" "'"
  printf 'Say when the compost goes, so the collectors do not wait.   \n'
  printf '\n'
  printf '\n'
  printf '   \n'
  printf '# On branch board\n'
  printf 'Signed-off-by: Day Baker <day@yard.example>\n'
  sed -n '/^---$/,$p' board.part
} > supplied/noisy.mbox

rm -f cold.part board.part
