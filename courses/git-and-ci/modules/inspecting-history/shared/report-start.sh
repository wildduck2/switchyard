# The eight-commit history from the log formatting lesson, with every date and identity fixed, so a
# report built from it is byte-identical on every machine — short hashes included. REPORT_DIR chooses
# where it goes. Three authors appear, and one commit is authored by Day Baker and committed by
# Hillside Bakery three days later, which is what the author and committer filters separate.
# An existing repository is left alone, so pressing the setup button twice cannot rebuild it under a
# solution. The identity on each commit is passed with -c, so a learner who has configured none still
# gets commits and their --global settings are untouched.
set -eu
: "${REPORT_DIR:=/home/learner/lab/inspecting-history/reports}"
if git -C "$REPORT_DIR" rev-parse --is-inside-work-tree >/dev/null 2>&1; then
  exit 0
fi
mkdir -p "$REPORT_DIR"
cd "$REPORT_DIR"
git init -b main -q

printf 'sourdough 12\nrye 8\n' > recipes.txt
git add recipes.txt
GIT_AUTHOR_DATE='2026-03-02T09:15:00+02:00' GIT_COMMITTER_DATE='2026-03-02T09:15:00+02:00' \
  git -c user.name='Hillside Bakery' -c user.email=bakery@example.com commit -q -m 'Record the first order sheet'

printf 'olive 3\n' >> recipes.txt
GIT_AUTHOR_DATE='2026-03-09T11:40:00+02:00' GIT_COMMITTER_DATE='2026-03-09T11:40:00+02:00' \
  git -c user.name='Night Baker' -c user.email=night@example.com commit -q -a -m 'Add the olive loaf'

git switch -q -c specials
printf 'cinnamon 6\n' > specials.txt
git add specials.txt
GIT_AUTHOR_DATE='2026-04-06T08:05:00+02:00' GIT_COMMITTER_DATE='2026-04-06T08:05:00+02:00' \
  git -c user.name='Night Baker' -c user.email=night@example.com commit -q -m 'Add the weekend specials'
printf 'cinnamon,2.10\n' > specials-prices.csv
git add specials-prices.csv
GIT_AUTHOR_DATE='2026-04-13T17:20:00+02:00' GIT_COMMITTER_DATE='2026-04-13T17:20:00+02:00' \
  git -c user.name='Hillside Bakery' -c user.email=bakery@example.com commit -q -m 'Price the weekend specials'

git switch -q main
printf 'sourdough,3.20\nrye,2.80\n' > prices.csv
git add prices.csv
GIT_AUTHOR_DATE='2026-04-20T10:00:00+02:00' GIT_COMMITTER_DATE='2026-04-20T10:00:00+02:00' \
  git -c user.name='Hillside Bakery' -c user.email=bakery@example.com commit -q -m 'Publish the first price list'

printf 'Deliveries start at six\n' > delivery.txt
git add delivery.txt
GIT_AUTHOR_DATE='2026-05-01T18:30:00+09:00' GIT_COMMITTER_DATE='2026-05-04T14:30:00+02:00' \
  git -c user.name='Day Baker' -c user.email=day@example.com \
      -c committer.name='Hillside Bakery' -c committer.email=bakery@example.com \
      commit -q -m 'Note the delivery time'

GIT_AUTHOR_DATE='2026-05-11T09:00:00+02:00' GIT_COMMITTER_DATE='2026-05-11T09:00:00+02:00' \
  git -c user.name='Hillside Bakery' -c user.email=bakery@example.com \
      merge -q --no-ff -m 'Merge the weekend specials' specials

sed -i 's/^sourdough 12$/sourdough 14/' recipes.txt
GIT_AUTHOR_DATE='2026-06-01T07:45:00+02:00' GIT_COMMITTER_DATE='2026-06-01T07:45:00+02:00' \
  git -c user.name='Night Baker' -c user.email=night@example.com commit -q -a -m 'Raise the sourdough order'
