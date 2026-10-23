# Sixteen commits of yard work, one of which broke the price total. BISECT_DIR chooses where it goes and
# BISECT_SHAPE what the series looks like:
#   plain  total.sh sits at the top level from the first commit to the last
#   gap    the tenth commit moves total.sh into bin/ and the eleventh puts a wrapper back, so at the
#          tenth commit sh total.sh cannot run at all and has to be skipped
# The first commit adds prices.txt and total.sh, which prints 20.50. The ninth, "Tidy the total script",
# replaces printf with print, so from there on it prints 20.5 instead. Everything else is diary entries.
# An existing repository is left alone, so pressing the setup button twice cannot rebuild it under a
# solution. The dates and the identity are fixed, so every commit has the same hash for everybody; the
# identity is --local, so a learner who has configured none still gets commits and their --global
# settings are untouched.
set -eu
: "${BISECT_DIR:=/home/learner/lab/advanced-git/bisect}"
: "${BISECT_SHAPE:=plain}"
if git -C "$BISECT_DIR" rev-parse --is-inside-work-tree >/dev/null 2>&1; then
  exit 0
fi
mkdir -p "$BISECT_DIR"
cd "$BISECT_DIR"
git init -b main -q
git config set --local user.name 'Hillside Bakery'
git config set --local user.email bakery@example.com

yard_commit() {
  GIT_AUTHOR_DATE="2026-09-$1T07:00:00+00:00" GIT_COMMITTER_DATE="2026-09-$1T07:00:00+00:00" \
    git commit -q -m "$2"
}

printf 'sourdough:4.20\nrye:3.80\nseeded:4.50\ncheese pasty:3.60\ncarrot slice:4.40\n' > prices.txt
cat > total.sh <<'SH'
#!/bin/sh
# Add up the counter price list.
awk -F: '{ total += $2 } END { printf "%.2f\n", total }' prices.txt
SH
git add -A
yard_commit 01 'Start the price total'

printf 'Monday: ovens on at five.\n' > diary.md
git add -A
yard_commit 02 'Open the yard diary'

i=3
for day in Tuesday Wednesday Thursday Friday Saturday Sunday; do
  printf '%s: nothing out of the ordinary.\n' "$day" >> diary.md
  git add -A
  yard_commit "0$i" "Note $day in the diary"
  i=$((i + 1))
done

cat > total.sh <<'SH'
#!/bin/sh
# Add up the counter price list.
awk -F: '{ total += $2 } END { print total }' prices.txt
SH
git add -A
yard_commit 09 'Tidy the total script'

if [ "$BISECT_SHAPE" = gap ]; then
  mkdir bin
  git mv total.sh bin/total.sh
  git add -A
  yard_commit 10 'Move the total script into bin'
  cat > total.sh <<'SH'
#!/bin/sh
# Add up the counter price list, wherever it now lives.
exec sh bin/total.sh
SH
  git add -A
  yard_commit 11 'Call the moved script from the top level'
  i=12
  set -- Wednesday Thursday Friday Saturday Sunday
else
  i=10
  set -- Monday Tuesday Wednesday Thursday Friday Saturday Sunday
fi

for day in "$@"; do
  printf 'Second %s: nothing out of the ordinary.\n' "$day" >> diary.md
  git add -A
  yard_commit "$i" "Note the second $day in the diary"
  i=$((i + 1))
done
