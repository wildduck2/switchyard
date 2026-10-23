# The attribution history from the lesson on blame, for practising -w, -M, -C and the ignore file.
# BLAME_DIR chooses where it goes. Every date and identity is fixed, so the commit hashes are the
# same on every machine and a blame listing can be compared byte for byte. The seven commits are:
# the original products and notes, a whitespace-only alignment, two additions, a move of two
# products to the bottom, a menu copied out of the notes, a conversion to CSV, and one commit in a
# subdirectory so that git last-modified has a tree to report.
# An existing repository is left alone, so pressing the setup button twice cannot rebuild it under a
# solution. Each commit carries its identity with -c, so a learner who has configured none still
# gets this history and their --global settings are untouched.
set -eu
: "${BLAME_DIR:=/home/learner/lab/inspecting-history/attribution}"
if git -C "$BLAME_DIR" rev-parse --is-inside-work-tree >/dev/null 2>&1; then
  exit 0
fi
mkdir -p "$BLAME_DIR"
cd "$BLAME_DIR"
git init -b main -q
git config set --local user.name 'Hillside Bakery'
git config set --local user.email bakery@example.com

printf 'sourdough 12\nrye 8\nolive 3\nspelt 6\n' > recipes.txt
printf 'Weekly order sheet\nDeliveries start at six\nThe second oven needs service\nStaff meeting on Mondays\n' > notes.md
git add .
GIT_AUTHOR_DATE='2026-07-01T09:00:00+02:00' GIT_COMMITTER_DATE='2026-07-01T09:00:00+02:00' \
  git -c user.name='Hillside Bakery' -c user.email=bakery@example.com commit -q -m 'Record the order sheet and the notes'

printf 'sourdough   12\nrye          8\nolive        3\nspelt        6\n' > recipes.txt
GIT_AUTHOR_DATE='2026-07-05T11:30:00+02:00' GIT_COMMITTER_DATE='2026-07-05T11:30:00+02:00' \
  git -c user.name='Night Baker' -c user.email=night@example.com commit -q -a -m 'Line up the quantities'

printf 'baguette    20\nfocaccia     4\n' >> recipes.txt
GIT_AUTHOR_DATE='2026-07-09T08:15:00+02:00' GIT_COMMITTER_DATE='2026-07-09T08:15:00+02:00' \
  git -c user.name='Day Baker' -c user.email=day@example.com commit -q -a -m 'Add the baguette and the focaccia'

printf 'olive        3\nspelt        6\nbaguette    20\nfocaccia     4\nsourdough   12\nrye          8\n' > recipes.txt
GIT_AUTHOR_DATE='2026-07-14T16:45:00+02:00' GIT_COMMITTER_DATE='2026-07-14T16:45:00+02:00' \
  git -c user.name='Night Baker' -c user.email=night@example.com commit -q -a -m 'Put the two staples at the bottom'

printf 'Deliveries start at six\nThe second oven needs service\nOpen at seven\n' > menu.md
git add menu.md
GIT_AUTHOR_DATE='2026-07-20T10:05:00+02:00' GIT_COMMITTER_DATE='2026-07-20T10:05:00+02:00' \
  git -c user.name='Hillside Bakery' -c user.email=bakery@example.com commit -q -m 'Start a menu from the notes'

printf 'olive,3\nspelt,6\nbaguette,20\nfocaccia,4\nsourdough,12\nrye,8\n' > recipes.txt
GIT_AUTHOR_DATE='2026-07-27T07:40:00+02:00' GIT_COMMITTER_DATE='2026-07-27T07:40:00+02:00' \
  git -c user.name='Day Baker' -c user.email=day@example.com commit -q -a -m 'Convert the order sheet to CSV'

mkdir -p docs
printf 'the long version\n' > docs/history.md
git add docs/history.md
GIT_AUTHOR_DATE='2026-08-03T12:00:00+02:00' GIT_COMMITTER_DATE='2026-08-03T12:00:00+02:00' \
  git -c user.name='Hillside Bakery' -c user.email=bakery@example.com commit -q -m 'Start the long version'
