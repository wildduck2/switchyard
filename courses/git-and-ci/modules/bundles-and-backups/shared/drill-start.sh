# A backup set and nothing else: the server, its submodule source and every working copy
# are gone. backup/ holds history.bundle, dep.bundle, the settings, the hooks, the
# description, the LFS objects and a manifest of the refs as they were.
# DRILL_DIR is the working folder.
set -eu
: "${DRILL_DIR:=/home/learner/lab/bundles-and-backups/drill}"
if [ -d "$DRILL_DIR" ]; then
  exit 0
fi
mkdir -p "$DRILL_DIR"
cd "$DRILL_DIR"
export GIT_AUTHOR_NAME=Yard GIT_AUTHOR_EMAIL=yard@example.invalid
export GIT_COMMITTER_NAME=Yard GIT_COMMITTER_EMAIL=yard@example.invalid
git init -q -b main dep
git -C dep config set user.name Dep
git -C dep config set user.email dep@example.invalid
printf 'the dependency\n' > dep/dep.md
git -C dep add dep.md
GIT_AUTHOR_DATE="2026-08-01T07:00:00+00:00" GIT_COMMITTER_DATE="2026-08-01T07:00:00+00:00" \
  git -C dep commit -q -m "dep: first"
git clone -q --bare dep dep.git
rm -rf dep
git init -q -b main yard
cd yard
git config set user.name Yard
git config set user.email yard@example.invalid
n=1
while [ "$n" -le 3 ]; do
  printf 'entry %s\n' "$n" > "entry$n.md"
  git add "entry$n.md"
  GIT_AUTHOR_DATE="2026-09-0${n}T07:00:00+00:00" GIT_COMMITTER_DATE="2026-09-0${n}T07:00:00+00:00" \
    git commit -q -m "yard: entry $n"
  n=$((n + 1))
done
GIT_AUTHOR_DATE="2026-09-03T07:30:00+00:00" GIT_COMMITTER_DATE="2026-09-03T07:30:00+00:00" \
  git tag -a v1 -m "yard: the first three"
GIT_AUTHOR_DATE="2026-09-03T08:00:00+00:00" GIT_COMMITTER_DATE="2026-09-03T08:00:00+00:00" \
  git notes add -m "checked by hand" main
cd ..
git clone -q --bare yard srv.git
cd srv.git
git config set receive.denyNonFastForwards true
git config set gc.auto 0
git config set core.logAllRefUpdates true
printf 'The yard, canonical copy\n' > description
printf '#!/bin/sh\nprintf "yard: every push is logged\\n"\n' > hooks/pre-receive
chmod +x hooks/pre-receive
git update-ref refs/notes/commits "$(git -C ../yard rev-parse refs/notes/commits)"
cd ..
# a working copy adds the submodule and the large file, and pushes
git clone -q srv.git work
cd work
git config set user.name Work
git config set user.email work@example.invalid
git -c protocol.file.allow=always submodule add -q ../dep.git dep
GIT_AUTHOR_DATE="2026-09-04T07:00:00+00:00" GIT_COMMITTER_DATE="2026-09-04T07:00:00+00:00" \
  git commit -q -m "work: add the dependency"
git lfs install --local > /dev/null
git lfs track "*.bin" > /dev/null
yes yard | head -c 200000 > blob.bin
git add .gitattributes blob.bin
GIT_AUTHOR_DATE="2026-09-04T08:00:00+00:00" GIT_COMMITTER_DATE="2026-09-04T08:00:00+00:00" \
  git commit -q -m "work: a large file through LFS"
git push -q origin main 2>/dev/null
cd ..
# the backup set, taken the night before
mkdir -p backup/hooks backup/lfs
git -C srv.git bundle create ../backup/history.bundle --all -q 2>/dev/null || \
  git -C srv.git bundle create ../backup/history.bundle --all
git -C dep.git bundle create ../backup/dep.bundle --all
git -C srv.git config list --local \
  | grep -v "^core.repositoryformatversion=\|^core.filemode=\|^core.bare=\|^remote\." \
  > backup/config.txt
cp srv.git/hooks/pre-receive backup/hooks/pre-receive
cp srv.git/description backup/description
cp -a work/.git/lfs/objects backup/lfs/objects
git -C srv.git for-each-ref --format="%(objectname) %(refname)" > backup/manifest.txt
# total loss
rm -rf srv.git dep.git work yard
