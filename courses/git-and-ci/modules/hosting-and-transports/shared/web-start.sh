# One bare repository, the kind a hosting service would keep for you, with enough in it to stand in
# for a project: two authors, a branch that is ahead of main, a tag, and the description file every
# repository starts with.
# WEB_DIR is the learner's working folder. The repository is /srv/git/<the last part of WEB_DIR>,
# owned by the learner, and holds yard.git: main with three commits, specials two commits ahead of
# it, and the annotated tag v1 on the second commit of main.
# WEB_SHAPE decides what is in the working folder:
#   bare    nothing but the folder; everything is done against the repository itself
#   cloned  work, a clone of the repository made over the filesystem, with a local branch for each
#           of the two on the server
# The dates and the identities of the commits are fixed, so every commit has the same hash for
# everybody. An existing working folder is left alone, so pressing the setup button twice cannot
# rebuild a repository under a solution.
set -eu
: "${WEB_DIR:=/home/learner/lab/hosting-and-transports/web}"
: "${WEB_SHAPE:=bare}"
SRV="/srv/git/$(basename "$WEB_DIR")"
if [ -d "$WEB_DIR" ]; then
  exit 0
fi

sudo mkdir -p /srv/git
sudo rm -rf "$SRV"
sudo mkdir -p "$SRV"
sudo chown learner:learner "$SRV"
git init -q --bare -b main "$SRV/yard.git"

mkdir -p "$WEB_DIR"
cd "$WEB_DIR"
git init -q -b main seed
cd "$WEB_DIR/seed"

printf 'The yard opens at five.\n' > yard.md
git add yard.md
GIT_AUTHOR_NAME='Day Baker' GIT_AUTHOR_EMAIL=day@example.com \
  GIT_COMMITTER_NAME='Day Baker' GIT_COMMITTER_EMAIL=day@example.com \
  GIT_AUTHOR_DATE='2026-09-20T07:00:00+00:00' GIT_COMMITTER_DATE='2026-09-20T07:00:00+00:00' \
  git commit -q -m 'Start the yard book'

printf 'Deck oven: 40 minutes\nRack oven: 25 minutes\n' > oven.md
git add oven.md
GIT_AUTHOR_NAME='Night Baker' GIT_AUTHOR_EMAIL=night@example.com \
  GIT_COMMITTER_NAME='Night Baker' GIT_COMMITTER_EMAIL=night@example.com \
  GIT_AUTHOR_DATE='2026-09-21T07:00:00+00:00' GIT_COMMITTER_DATE='2026-09-21T07:00:00+00:00' \
  git commit -q -m 'Add the oven list'
GIT_COMMITTER_NAME='Night Baker' GIT_COMMITTER_EMAIL=night@example.com \
  GIT_COMMITTER_DATE='2026-09-21T07:05:00+00:00' git tag -a v1 -m 'First full week'

printf 'The yard opens at five.\nThe gate is locked at nine.\n' > yard.md
GIT_AUTHOR_NAME='Day Baker' GIT_AUTHOR_EMAIL=day@example.com \
  GIT_COMMITTER_NAME='Day Baker' GIT_COMMITTER_EMAIL=day@example.com \
  GIT_AUTHOR_DATE='2026-09-22T07:00:00+00:00' GIT_COMMITTER_DATE='2026-09-22T07:00:00+00:00' \
  git commit -q -a -m 'Note the gate hour'

git switch -q -c specials
printf 'Monday: rye\n' > specials.md
git add specials.md
GIT_AUTHOR_NAME='Night Baker' GIT_AUTHOR_EMAIL=night@example.com \
  GIT_COMMITTER_NAME='Night Baker' GIT_COMMITTER_EMAIL=night@example.com \
  GIT_AUTHOR_DATE='2026-09-23T07:00:00+00:00' GIT_COMMITTER_DATE='2026-09-23T07:00:00+00:00' \
  git commit -q -m 'Start the specials board'

printf 'Monday: rye\nTuesday: olive\n' > specials.md
GIT_AUTHOR_NAME='Day Baker' GIT_AUTHOR_EMAIL=day@example.com \
  GIT_COMMITTER_NAME='Day Baker' GIT_COMMITTER_EMAIL=day@example.com \
  GIT_AUTHOR_DATE='2026-09-24T07:00:00+00:00' GIT_COMMITTER_DATE='2026-09-24T07:00:00+00:00' \
  git commit -q -a -m 'Add Tuesday to the board'

git switch -q main
git push -q "$SRV/yard.git" main specials v1

cd "$WEB_DIR"
rm -rf seed

if [ "$WEB_SHAPE" = cloned ]; then
  # a clone made over the filesystem, the way somebody with an account on the machine would make one
  git clone -q "$SRV/yard.git" "$WEB_DIR/work"
  git -C "$WEB_DIR/work" switch -q -c specials origin/specials
  git -C "$WEB_DIR/work" switch -q main
  git -C "$WEB_DIR/work" config set --local user.name 'Day Baker'
  git -C "$WEB_DIR/work" config set --local user.email day@example.com
fi
