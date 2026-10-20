# A working repository with six entries on main, a topic branch and an annotated tag, plus a clone
# taken when main was only three entries long, so that an incremental bundle has somewhere to be
# refused. BUNDLE_DIR is the working folder; yard is the repository and old is the clone left behind.
set -eu
: "${BUNDLE_DIR:=/home/learner/lab/bundles-and-backups/bundles}"
if [ -d "$BUNDLE_DIR" ]; then
  exit 0
fi
mkdir -p "$BUNDLE_DIR"
cd "$BUNDLE_DIR"
export GIT_AUTHOR_NAME=Yard GIT_AUTHOR_EMAIL=yard@example.invalid
export GIT_COMMITTER_NAME=Yard GIT_COMMITTER_EMAIL=yard@example.invalid
git init -q -b main yard
cd yard
n=1
while [ "$n" -le 3 ]; do
  printf 'entry %s\n' "$n" > "entry$n.md"
  git add "entry$n.md"
  GIT_AUTHOR_DATE="2026-09-0${n}T07:00:00+00:00" GIT_COMMITTER_DATE="2026-09-0${n}T07:00:00+00:00" \
    git commit -q -m "yard: entry $n"
  if [ "$n" = 2 ]; then
    GIT_AUTHOR_DATE="2026-09-02T07:30:00+00:00" GIT_COMMITTER_DATE="2026-09-02T07:30:00+00:00" \
      git tag -a v1 -m "yard: the first two"
  fi
  n=$((n + 1))
done
# the copy somebody took home, before the rest of the week happened
cd "$BUNDLE_DIR"
git clone -q --no-local yard old
# a branch of its own, and three more entries on main
cd yard
git switch -q -c topic
printf 'the rota\n' > rota.md
git add rota.md
GIT_AUTHOR_DATE="2026-09-03T07:30:00+00:00" GIT_COMMITTER_DATE="2026-09-03T07:30:00+00:00" \
  git commit -q -m "yard: the rota"
git switch -q main
n=4
while [ "$n" -le 6 ]; do
  printf 'entry %s\n' "$n" > "entry$n.md"
  git add "entry$n.md"
  GIT_AUTHOR_DATE="2026-09-0${n}T07:00:00+00:00" GIT_COMMITTER_DATE="2026-09-0${n}T07:00:00+00:00" \
    git commit -q -m "yard: entry $n"
  n=$((n + 1))
done
