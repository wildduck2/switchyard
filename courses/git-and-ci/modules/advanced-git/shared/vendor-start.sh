# Two small dependencies published as bare repositories, and a project that can take them in. VENDOR_DIR is
# the folder that holds all of it and VENDOR_SHAPE decides how far it has got:
#   plain    the dependencies and the project, with nothing vendored yet
#   linked   deps/labels.git is already a submodule at vendor/labels and committed, and that dependency has
#            moved on by one commit since
#   grafted  deps/recipes.git is already a subtree at vendor/recipes, and that dependency has moved on by
#            one commit since
# labels-src and recipes-src are where the two dependencies are written, deps/labels.git and
# deps/recipes.git are the copies everybody else fetches from, and yard is our own project. An existing
# repository is left alone, so pressing the setup button twice cannot rebuild it under a solution. The dates
# and the identity are fixed, so every commit has the same hash for everybody; the identity is --local, so a
# learner who has configured none still gets commits and their --global settings are untouched.
set -eu
: "${VENDOR_DIR:=/home/learner/lab/advanced-git/vendor}"
: "${VENDOR_SHAPE:=plain}"
if git -C "$VENDOR_DIR/yard" rev-parse --is-inside-work-tree >/dev/null 2>&1; then
  exit 0
fi
mkdir -p "$VENDOR_DIR/deps"
cd "$VENDOR_DIR"

git init -q -b main labels-src
cd labels-src
git config set --local user.name 'Hillside Bakery'
git config set --local user.email bakery@example.com
printf 'Sourdough: bake at six, sell by two.\n' > labels.md
git add labels.md
GIT_AUTHOR_DATE='2026-09-18T07:00:00+00:00' GIT_COMMITTER_DATE='2026-09-18T07:00:00+00:00' \
  git commit -q -m 'Write the sourdough label'
printf 'Rye: bake at seven, sell by three.\n' >> labels.md
GIT_AUTHOR_DATE='2026-09-19T07:00:00+00:00' GIT_COMMITTER_DATE='2026-09-19T07:00:00+00:00' \
  git commit -q -a -m 'Add the rye label'
cd ..
git clone -q --bare labels-src deps/labels.git

git init -q -b main recipes-src
cd recipes-src
git config set --local user.name 'Hillside Bakery'
git config set --local user.email bakery@example.com
printf 'Sourdough: 1000g flour, 700g water, 20g salt.\n' > recipes.md
git add recipes.md
GIT_AUTHOR_DATE='2026-09-18T08:00:00+00:00' GIT_COMMITTER_DATE='2026-09-18T08:00:00+00:00' \
  git commit -q -m 'Write the sourdough recipe'
cd ..
git clone -q --bare recipes-src deps/recipes.git

git init -q -b main yard
cd yard
git config set --local user.name 'Hillside Bakery'
git config set --local user.email bakery@example.com
printf 'The yard opens at five.\n' > yard.md
git add yard.md
GIT_AUTHOR_DATE='2026-09-20T07:00:00+00:00' GIT_COMMITTER_DATE='2026-09-20T07:00:00+00:00' \
  git commit -q -m 'Start the yard book'

if [ "$VENDOR_SHAPE" = linked ]; then
  git -c protocol.file.allow=always submodule add -q ../deps/labels.git vendor/labels 2>/dev/null
  GIT_AUTHOR_DATE='2026-09-21T07:00:00+00:00' GIT_COMMITTER_DATE='2026-09-21T07:00:00+00:00' \
    git commit -q -m 'Bring in the label templates'
  printf 'Pasty: bake at eight, sell by four.\n' >> ../labels-src/labels.md
  GIT_AUTHOR_DATE='2026-09-22T07:00:00+00:00' GIT_COMMITTER_DATE='2026-09-22T07:00:00+00:00' \
    git -C ../labels-src commit -q -a -m 'Add the pasty label'
  git -C ../labels-src push -q ../deps/labels.git main
fi

if [ "$VENDOR_SHAPE" = grafted ]; then
  GIT_AUTHOR_DATE='2026-09-24T07:00:00+00:00' GIT_COMMITTER_DATE='2026-09-24T07:00:00+00:00' \
    git subtree add -q --prefix vendor/recipes ../deps/recipes.git main >/dev/null 2>&1
  printf 'Rye: 800g rye flour, 200g wheat, 750g water, 20g salt.\n' >> ../recipes-src/recipes.md
  GIT_AUTHOR_DATE='2026-09-25T07:00:00+00:00' GIT_COMMITTER_DATE='2026-09-25T07:00:00+00:00' \
    git -C ../recipes-src commit -q -a -m 'Add the rye recipe'
  git -C ../recipes-src push -q ../deps/recipes.git main
fi
