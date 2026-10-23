# A bare repository that carries more than branches, so that refspecs have something to select.
# REFSPEC_DIR is the folder: REFSPEC_DIR/yard.git is the server and REFSPEC_DIR/day is the clone.
# On the server there are three branches (main, specials, deliveries), two tags (v1 and v2) and two
# proposed changes stored outside refs/heads as refs/review/1 and refs/review/2, which a normal
# fetch never looks at.
# REFSPEC_SHAPE decides what the server has done since the clone last fetched:
#   plain      nothing
#   gone       the deliveries branch and the v1 tag have been deleted on the server
#   rewritten  the specials branch has been rewritten, so its new commit is not a descendant of the
#              one the clone has
# The dates and the identities are fixed, so every commit has the same hash for everybody; the
# identities are --local, so a learner who has configured none still gets commits and their --global
# settings are untouched. An existing clone is left alone, so pressing the setup button twice cannot
# rebuild it under a solution.
set -eu
: "${REFSPEC_DIR:=/home/learner/lab/remotes-and-collaboration/refspecs}"
: "${REFSPEC_SHAPE:=plain}"
if [ -d "$REFSPEC_DIR/day/.git" ]; then
  exit 0
fi
mkdir -p "$REFSPEC_DIR"
cd "$REFSPEC_DIR"
rm -rf yard.git day hand
git init -q --bare -b main yard.git
git clone -q "file://$REFSPEC_DIR/yard.git" build 2>/dev/null
git -C build config set --local user.name 'Day Baker'
git -C build config set --local user.email day@example.com
cd "$REFSPEC_DIR/build"

printf 'The yard opens at five.\n' > yard.md
git add yard.md
GIT_AUTHOR_DATE='2026-09-20T07:00:00+00:00' GIT_COMMITTER_DATE='2026-09-20T07:00:00+00:00' \
  git commit -q -m 'Start the yard book'

printf 'Deck oven: 40 minutes\n' > oven.md
git add oven.md
GIT_AUTHOR_DATE='2026-09-21T07:00:00+00:00' GIT_COMMITTER_DATE='2026-09-21T07:00:00+00:00' \
  git commit -q -m 'Add the oven list'
git tag v1

printf 'The yard opens at five.\nThe gate is locked at nine.\n' > yard.md
GIT_AUTHOR_DATE='2026-09-22T07:00:00+00:00' GIT_COMMITTER_DATE='2026-09-22T07:00:00+00:00' \
  git commit -q -a -m 'Note the gate hour'
git tag v2
git push -q origin main
git push -q origin v1 v2

git switch -q -c specials
printf 'Monday: rye\n' > specials.md
git add specials.md
GIT_AUTHOR_DATE='2026-09-23T07:00:00+00:00' GIT_COMMITTER_DATE='2026-09-23T07:00:00+00:00' \
  git commit -q -m 'Start the specials board'
git push -q origin specials

git switch -q main
git switch -q -c deliveries
printf 'Deliveries before seven.\n' > deliveries.md
git add deliveries.md
GIT_AUTHOR_DATE='2026-09-24T07:00:00+00:00' GIT_COMMITTER_DATE='2026-09-24T07:00:00+00:00' \
  git commit -q -m 'Add the delivery window'
git push -q origin deliveries

git switch -q --detach main
printf 'Compost goes out on Thursday.\n' >> yard.md
GIT_AUTHOR_DATE='2026-09-25T07:00:00+00:00' GIT_COMMITTER_DATE='2026-09-25T07:00:00+00:00' \
  git commit -q -a -m 'Note the compost day'
git push -q origin HEAD:refs/review/1

git switch -q --detach main
printf 'Deck oven: 35 minutes\n' > oven.md
GIT_AUTHOR_DATE='2026-09-26T07:00:00+00:00' GIT_COMMITTER_DATE='2026-09-26T07:00:00+00:00' \
  git commit -q -a -m 'Shorten the oven time'
git push -q origin HEAD:refs/review/2

cd "$REFSPEC_DIR"
rm -rf build
git clone -q "file://$REFSPEC_DIR/yard.git" day
git -C day config set --local user.name 'Day Baker'
git -C day config set --local user.email day@example.com

if [ "$REFSPEC_SHAPE" = gone ]; then
  git -C yard.git update-ref -d refs/heads/deliveries
  git -C yard.git update-ref -d refs/tags/v1
  exit 0
fi

if [ "$REFSPEC_SHAPE" = rewritten ]; then
  git clone -q -b specials "file://$REFSPEC_DIR/yard.git" hand
  git -C hand config set --local user.name 'Night Baker'
  git -C hand config set --local user.email night@example.com
  printf 'Monday: rye\nTuesday: sourdough\n' > hand/specials.md
  GIT_AUTHOR_DATE='2026-09-27T07:00:00+00:00' GIT_COMMITTER_DATE='2026-09-27T07:00:00+00:00' \
    git -C hand commit -q -a --amend -m 'Start the specials board'
  git -C hand push -q --force origin specials
  rm -rf hand
  exit 0
fi
