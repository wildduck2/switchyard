# Everything a repository accumulates that is not an object: a server copy with its own hooks,
# config, description and reflog, and a working copy with a submodule, an LFS file, a stash,
# a staged change, an untracked file and an ignored one.
# SCOPE_DIR is the working folder; dep.git is the submodule source, srv.git the canonical
# server copy, yard the repository it was made from, and work the working copy.
set -eu
: "${SCOPE_DIR:=/home/learner/lab/bundles-and-backups/scope}"
if [ -d "$SCOPE_DIR" ]; then
  exit 0
fi
mkdir -p "$SCOPE_DIR"
cd "$SCOPE_DIR"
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
while [ "$n" -le 4 ]; do
  printf 'entry %s\n' "$n" > "entry$n.md"
  git add "entry$n.md"
  GIT_AUTHOR_DATE="2026-09-0${n}T07:00:00+00:00" GIT_COMMITTER_DATE="2026-09-0${n}T07:00:00+00:00" \
    git commit -q -m "yard: entry $n"
  n=$((n + 1))
done
GIT_AUTHOR_DATE="2026-09-04T07:30:00+00:00" GIT_COMMITTER_DATE="2026-09-04T07:30:00+00:00" \
  git tag -a v1 -m "yard: the first four"
git switch -q -c rota
printf 'the rota\n' > rota.md
git add rota.md
GIT_AUTHOR_DATE="2026-09-04T08:00:00+00:00" GIT_COMMITTER_DATE="2026-09-04T08:00:00+00:00" \
  git commit -q -m "yard: the rota"
git switch -q main
GIT_AUTHOR_DATE="2026-09-04T09:00:00+00:00" GIT_COMMITTER_DATE="2026-09-04T09:00:00+00:00" \
  git notes add -m "checked by hand" main
cd ..
git clone -q --bare yard srv.git
cd srv.git
# the things a server copy carries that a pack cannot
git config set receive.denyNonFastForwards true
git config set gc.auto 0
git config set core.logAllRefUpdates true
printf 'The yard, canonical copy\n' > description
printf '#!/bin/sh\nprintf "yard: every push is logged\\n"\n' > hooks/pre-receive
chmod +x hooks/pre-receive
git update-ref refs/notes/commits "$(git -C ../yard rev-parse refs/notes/commits)"
cd ..
# one real push, so the server has a reflog with something in it
printf 'entry 5\n' > yard/entry5.md
git -C yard add entry5.md
GIT_AUTHOR_DATE="2026-09-05T07:00:00+00:00" GIT_COMMITTER_DATE="2026-09-05T07:00:00+00:00" \
  git -C yard commit -q -m "yard: entry 5"
git -C yard push -q ../srv.git main
# the working copy, with everything a day of work leaves behind
git clone -q srv.git work
cd work
git config set user.name Work
git config set user.email work@example.invalid
printf 'build/\n*.tmp\n' > .gitignore
git add .gitignore
GIT_AUTHOR_DATE="2026-09-06T07:00:00+00:00" GIT_COMMITTER_DATE="2026-09-06T07:00:00+00:00" \
  git commit -q -m "work: ignore the build directory"
git -c protocol.file.allow=always submodule add -q ../dep.git dep
GIT_AUTHOR_DATE="2026-09-06T08:00:00+00:00" GIT_COMMITTER_DATE="2026-09-06T08:00:00+00:00" \
  git commit -q -m "work: add the dependency"
git lfs install --local > /dev/null
git lfs track "*.bin" > /dev/null
yes yard | head -c 200000 > blob.bin
git add .gitattributes blob.bin
GIT_AUTHOR_DATE="2026-09-06T09:00:00+00:00" GIT_COMMITTER_DATE="2026-09-06T09:00:00+00:00" \
  git commit -q -m "work: a large file through LFS"
printf 'scratch\n' > notes.txt
mkdir -p build
printf 'log line\n' > build/out.log
printf 'staged change\n' >> entry1.md
git add entry1.md
printf 'the stash\n' > stash.md
git add stash.md
GIT_AUTHOR_DATE="2026-09-06T10:00:00+00:00" GIT_COMMITTER_DATE="2026-09-06T10:00:00+00:00" \
  git stash push -q -m "work in progress" stash.md
