# A repository big enough to want less of, and a bare copy to clone from. BIG_DIR is the folder that holds
# them and BIG_SHAPE decides which pair is built:
#   plain    yard, with three commits over recipes, signs and a 120000 byte photos/poster.txt, and
#            shared.git, a bare copy with uploadpack.allowFilter turned on so that it will serve a
#            partial clone
#   posters  posters, holding yard.md and an uncommitted 120000 byte poster.png with no Git LFS set up
#            yet, and posters-shared.git, an empty bare repository it already has as origin
# The big files are made from a single repeated character, so their content is the same for everybody. An
# existing repository is left alone, so pressing the setup button twice cannot rebuild it under a solution.
# The dates and the identity are fixed, so every commit has the same hash for everybody; the identity is
# --local, so a learner who has configured none still gets commits and their --global settings are
# untouched.
set -eu
: "${BIG_DIR:=/home/learner/lab/advanced-git/big}"
: "${BIG_SHAPE:=plain}"
mkdir -p "$BIG_DIR"
cd "$BIG_DIR"

if [ "$BIG_SHAPE" = posters ]; then
  if git -C "$BIG_DIR/posters" rev-parse --is-inside-work-tree >/dev/null 2>&1; then
    exit 0
  fi
  git init -q --bare -b main posters-shared.git
  git init -q -b main posters
  cd posters
  git config set --local user.name 'Hillside Bakery'
  git config set --local user.email bakery@example.com
  git remote add origin ../posters-shared.git
  printf 'The yard opens at five.\n' > yard.md
  git add yard.md
  GIT_AUTHOR_DATE='2026-09-20T07:00:00+00:00' GIT_COMMITTER_DATE='2026-09-20T07:00:00+00:00' \
    git commit -q -m 'Start the yard book'
  head -c 120000 /dev/zero | tr '\0' 'P' > poster.png
  exit 0
fi

if git -C "$BIG_DIR/yard" rev-parse --is-inside-work-tree >/dev/null 2>&1; then
  exit 0
fi
git init -q -b main yard
cd yard
git config set --local user.name 'Hillside Bakery'
git config set --local user.email bakery@example.com
mkdir recipes signs photos
printf 'Sourdough: 1000g flour, 700g water, 20g salt.\n' > recipes/sourdough.md
printf 'Rye: 800g rye flour, 200g wheat, 750g water.\n' > recipes/rye.md
printf 'Counter sign: open at seven.\n' > signs/counter.md
printf 'The yard opens at five.\n' > yard.md
git add -A
GIT_AUTHOR_DATE='2026-09-20T07:00:00+00:00' GIT_COMMITTER_DATE='2026-09-20T07:00:00+00:00' \
  git commit -q -m 'Start the yard book'
printf 'Rye: 800g rye flour, 200g wheat, 760g water.\n' > recipes/rye.md
GIT_AUTHOR_DATE='2026-09-21T07:00:00+00:00' GIT_COMMITTER_DATE='2026-09-21T07:00:00+00:00' \
  git commit -q -a -m 'Wetten the rye dough'
head -c 120000 /dev/zero | tr '\0' 'a' > photos/poster.txt
git add -A
GIT_AUTHOR_DATE='2026-09-22T07:00:00+00:00' GIT_COMMITTER_DATE='2026-09-22T07:00:00+00:00' \
  git commit -q -m 'Add the poster'
cd ..
git clone -q --bare yard shared.git
git -C shared.git config set uploadpack.allowFilter true
