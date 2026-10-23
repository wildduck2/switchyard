# A mirror that serves bundles beside a repository: srv.git is the bare repository the clone
# talks to, and mirror holds a complete bundle cut when main was three entries long, an
# incremental for the three entries after it, and a bundle list naming both.
# URI_DIR is the working folder.
set -eu
: "${URI_DIR:=/home/learner/lab/bundles-and-backups/uris}"
if [ -d "$URI_DIR" ]; then
  exit 0
fi
mkdir -p "$URI_DIR/mirror"
cd "$URI_DIR"
export GIT_AUTHOR_NAME=Yard GIT_AUTHOR_EMAIL=yard@example.invalid
export GIT_COMMITTER_NAME=Yard GIT_COMMITTER_EMAIL=yard@example.invalid
git init -q -b main yard
cd yard
# an identity in the repository itself, so a later commit in this lab needs no setup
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
git bundle create -q ../mirror/old.bundle --all
old=$(git rev-parse main)
while [ "$n" -le 6 ]; do
  printf 'entry %s\n' "$n" > "entry$n.md"
  git add "entry$n.md"
  GIT_AUTHOR_DATE="2026-09-0${n}T07:00:00+00:00" GIT_COMMITTER_DATE="2026-09-0${n}T07:00:00+00:00" \
    git commit -q -m "yard: entry $n"
  n=$((n + 1))
done
git bundle create -q ../mirror/new.bundle "$old..main"
cd ..
git clone -q --bare yard srv.git
git -C srv.git gc -q
# the bundle list: one section of settings, then a section per bundle, and the uris are
# relative to the list itself so the whole mirror can move in one piece
printf '[bundle]\n\tversion = 1\n\tmode = all\n\theuristic = creationToken\n' > mirror/list.txt
printf '[bundle "old"]\n\turi = old.bundle\n\tcreationToken = 1\n' >> mirror/list.txt
printf '[bundle "new"]\n\turi = new.bundle\n\tcreationToken = 2\n' >> mirror/list.txt
