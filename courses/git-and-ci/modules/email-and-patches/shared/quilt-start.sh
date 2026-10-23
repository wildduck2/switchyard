# A repository and two quilt series, for importing patches that were never mail.
# QUILT_DIR is the learner's working folder. It holds book, a repository with two commits, and
# two patch directories in quilt's layout: a file called series listing the patches in the order
# they apply, and one file per patch holding a description and a diff.
#   patches      three patches; the third has neither a From: nor a Date: line, so its author has
#                to be supplied and its date is the import's own
#   patches-v2   the same three with one line of the third one changed, for comparing imports
# The commits have fixed dates, identities and content, so every hash is the same for everybody.
# An existing working folder is left alone, so pressing the setup button twice cannot rebuild a
# repository under a solution.
set -eu
: "${QUILT_DIR:=/home/learner/lab/email-and-patches/quilt}"
if [ -d "$QUILT_DIR" ]; then
  exit 0
fi

mkdir -p "$QUILT_DIR"
cd "$QUILT_DIR"
git init -q -b main book
cd "$QUILT_DIR/book"
git config set --local user.name 'Yard Keeper'
git config set --local user.email keeper@yard.example

printf '%s\n' \
  'The yard opens at five.' \
  'The gate is locked at nine.' \
  'The compost goes out on Thursday.' \
  > yard.md
printf 'Deck oven: 40 minutes\nRack oven: 25 minutes\n' > oven.md
git add .
GIT_AUTHOR_DATE='2026-09-18T07:00:00+00:00' GIT_COMMITTER_DATE='2026-09-18T07:00:00+00:00' \
  git commit -q -m 'Start the yard book'
printf 'Steam: 12 seconds\n' >> oven.md
GIT_AUTHOR_DATE='2026-09-19T07:00:00+00:00' GIT_COMMITTER_DATE='2026-09-19T07:00:00+00:00' \
  git commit -q -a -m 'Note the steam time'

# the three changes, built as commits so the diffs are real, then written out as quilt patches
git switch -q -c build
printf 'Stall 1: bread\nStall 2: jam\n' > stalls.md
git add stalls.md
GIT_AUTHOR_NAME='Day Baker' GIT_AUTHOR_EMAIL='day@yard.example' \
GIT_AUTHOR_DATE='2026-09-21T07:00:00+00:00' GIT_COMMITTER_DATE='2026-09-21T07:00:00+00:00' \
  git commit -q -m 'Add the stall list

Two stalls to start with, so the board has something on it.

Signed-off-by: Day Baker <day@yard.example>'

printf 'Stall 3: cheese\n' >> stalls.md
GIT_AUTHOR_NAME='Night Baker' GIT_AUTHOR_EMAIL='night@yard.example' \
GIT_AUTHOR_DATE='2026-09-22T07:00:00+00:00' GIT_COMMITTER_DATE='2026-09-22T07:00:00+00:00' \
  git commit -q -a -m 'Add the cheese stall

The cheesemonger asked for a corner near the door.

Signed-off-by: Night Baker <night@yard.example>
Acked-by: Day Baker <day@yard.example>'

sed -i '1s/five/half past four/' yard.md
GIT_AUTHOR_DATE='2026-09-23T07:00:00+00:00' GIT_COMMITTER_DATE='2026-09-23T07:00:00+00:00' \
  git commit -q -a -m 'Open the yard earlier

The bread is out of the oven by four, so the gate may as well be open.

Signed-off-by: Yard Keeper <keeper@yard.example>'

mkdir -p "$QUILT_DIR/patches"
git format-patch -q --no-signature --no-numbered -o "$QUILT_DIR/out" main..build
cd "$QUILT_DIR/out"
set -- 0001-Add-the-stall-list.patch 0002-Add-the-cheese-stall.patch 0003-Open-the-yard-earlier.patch
# a quilt patch is a description and a diff, with none of mail's envelope: drop the mbox From
# line that format-patch puts first, and the [PATCH] prefix a mailing list would have added
tail -n +2 "$1" | sed 's/^Subject: \[PATCH\] /Subject: /' > "$QUILT_DIR/patches/stall-list.patch"
tail -n +2 "$2" | sed 's/^Subject: \[PATCH\] /Subject: /' > "$QUILT_DIR/patches/cheese-stall.patch"
# the third one loses its From: and Date: lines, so importing it needs an author from elsewhere
# and takes the date of the import
tail -n +2 "$3" | sed 's/^Subject: \[PATCH\] /Subject: /' | grep -v -E '^(Date|From): ' \
  > "$QUILT_DIR/patches/open-earlier.patch"
cd "$QUILT_DIR"
rm -rf out
{
  printf '# the stalls, in the order they were written\n'
  printf 'stall-list.patch\n'
  printf 'cheese-stall.patch\n'
  printf 'open-earlier.patch\n'
} > patches/series

# the second round: the same three patches, with the new opening time half an hour earlier
cp -r patches patches-v2
sed -i 's/half past four/half past three/' patches-v2/open-earlier.patch

cd "$QUILT_DIR/book"
git switch -q main
git branch -q -D build
