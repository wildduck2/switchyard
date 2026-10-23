# Nine commits written by three people under seven different identities: a shell with the wrong name, a
# laptop with a local email address, a web editor with a no-reply address, one commit applied by somebody
# other than its author, and one with a Co-authored-by trailer. MAILMAP_DIR chooses where it goes and
# MAILMAP_SHAPE what is in it:
#   messy   no .mailmap, so every identity counts separately
#   mapped  a tenth commit adds a .mailmap that resolves all seven to three people
# The dates and the identities are fixed, so every listing is the same for everybody. The identity is set
# per commit, so a learner who has configured none still gets commits and their --global settings are
# untouched.
set -eu
: "${MAILMAP_DIR:=/home/learner/lab/inspecting-history/contributors}"
: "${MAILMAP_SHAPE:=messy}"
if git -C "$MAILMAP_DIR" rev-parse --is-inside-work-tree >/dev/null 2>&1; then
  exit 0
fi
mkdir -p "$MAILMAP_DIR"
cd "$MAILMAP_DIR"
git init -b main -q

c() { # c <date> <name> <email> <message>
  GIT_AUTHOR_DATE="$1T09:00:00+00:00" GIT_COMMITTER_DATE="$1T09:00:00+00:00" \
    git -c user.name="$2" -c user.email="$3" commit -q -a -m "$4"
}

printf 'sourdough 12\nrye 8\n' > orders.txt
git add orders.txt
GIT_AUTHOR_DATE='2026-09-10T09:00:00+00:00' GIT_COMMITTER_DATE='2026-09-10T09:00:00+00:00' \
  git -c user.name='Hillside Bakery' -c user.email=bakery@example.com commit -q -m 'Record the order sheet'

printf 'olive 3\n' >> orders.txt
c 2026-09-11 hillside bakery@localhost 'Add the olive loaf'

printf 'sourdough,3.20\n' > prices.csv
git add prices.csv
c 2026-09-12 'Day Baker' day@example.com 'Price the morning bakes'

printf 'rye,2.80\n' >> prices.csv
c 2026-09-13 Day day@example.com 'Fix the rye price'

printf 'spelt,3.90\n' >> prices.csv
c 2026-09-14 day.baker day@users.noreply.example.com 'Add the spelt row'

printf 'Deliveries start at six\n' > notes.md
git add notes.md
c 2026-09-15 'Night Baker' night@example.com 'Note the evening deliveries'

printf 'The late run leaves at eight\n' >> notes.md
c 2026-09-16 'N. Baker' night@example.com 'Correct the delivery time'

printf 'focaccia 4\n' >> orders.txt
GIT_AUTHOR_DATE='2026-09-17T09:00:00+00:00' GIT_COMMITTER_DATE='2026-09-17T09:00:00+00:00' \
  GIT_AUTHOR_NAME='Day Baker' GIT_AUTHOR_EMAIL=day@example.com \
  git -c user.name='Hillside Bakery' -c user.email=bakery@example.com \
  commit -q -a -m 'Apply the patch from the day shift'

printf 'Returns are counted on arrival\n' >> notes.md
GIT_AUTHOR_DATE='2026-09-18T09:00:00+00:00' GIT_COMMITTER_DATE='2026-09-18T09:00:00+00:00' \
  git -c user.name='Hillside Bakery' -c user.email=bakery@example.com \
  commit -q -a -m 'Rewrite the notes together

Co-authored-by: Night Baker <night@example.com>'

if [ "$MAILMAP_SHAPE" = mapped ]; then
  cat > .mailmap <<'TXT'
# Three people, seven identities.
Day Baker <day@example.com>
Night Baker <night@example.com>
Hillside Bakery <bakery@example.com> <bakery@localhost>
Day Baker <day@example.com> <day@users.noreply.example.com>
TXT
  git add .mailmap
  GIT_AUTHOR_DATE='2026-09-19T09:00:00+00:00' GIT_COMMITTER_DATE='2026-09-19T09:00:00+00:00' \
    git -c user.name='Hillside Bakery' -c user.email=bakery@example.com \
    commit -q -m 'Add a mailmap for the three of us'
fi
