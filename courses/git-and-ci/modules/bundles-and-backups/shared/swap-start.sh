# An air-gapped pair: hq holds the repository, and the only thing that moves between the two
# sites is the courier bag. The bag already holds three shipments: a complete bundle cut when
# main was at entry 3, and two incremental bundles cut on the two courier runs after it.
# SWAP_DIR is the working folder; hq is the repository and courier is the bag.
set -eu
: "${SWAP_DIR:=/home/learner/lab/bundles-and-backups/swap}"
if [ -d "$SWAP_DIR" ]; then
  exit 0
fi
mkdir -p "$SWAP_DIR/courier"
cd "$SWAP_DIR"
export GIT_AUTHOR_NAME=Yard GIT_AUTHOR_EMAIL=yard@example.invalid
export GIT_COMMITTER_NAME=Yard GIT_COMMITTER_EMAIL=yard@example.invalid
git init -q -b main hq
cd hq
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
git switch -q -c rota
printf 'the rota\n' > rota.md
git add rota.md
GIT_AUTHOR_DATE="2026-09-03T07:30:00+00:00" GIT_COMMITTER_DATE="2026-09-03T07:30:00+00:00" \
  git commit -q -m "yard: the rota"
git switch -q main
# the first courier run carried everything, as it stood then
git bundle create -q ../courier/full.bundle --all
sent=$(git rev-parse main)
n=4
while [ "$n" -le 5 ]; do
  printf 'entry %s\n' "$n" > "entry$n.md"
  git add "entry$n.md"
  GIT_AUTHOR_DATE="2026-09-0${n}T07:00:00+00:00" GIT_COMMITTER_DATE="2026-09-0${n}T07:00:00+00:00" \
    git commit -q -m "yard: entry $n"
  n=$((n + 1))
done
# the second run carried only what had happened since
git bundle create -q ../courier/ship2.bundle "$sent..main"
sent=$(git rev-parse main)
printf 'entry 6\n' > entry6.md
git add entry6.md
GIT_AUTHOR_DATE="2026-09-06T07:00:00+00:00" GIT_COMMITTER_DATE="2026-09-06T07:00:00+00:00" \
  git commit -q -m "yard: entry 6"
# and the third run, the same way again
git bundle create -q ../courier/ship3.bundle "$sent..main"
# Set SWAP_SITE to a non-empty value and the far site is here too: a clone of the complete
# bundle with both later shipments applied, an identity of its own, and one file not yet
# committed. The lesson builds that clone by hand; a task that starts after the clone asks
# for it this way.
if [ -n "${SWAP_SITE:-}" ]; then
  cd "$SWAP_DIR"
  git clone -q courier/full.bundle site
  git -C site config set user.name Site
  git -C site config set user.email site@example.invalid
  git -C site fetch -q ../courier/ship2.bundle main
  git -C site merge -q --ff-only FETCH_HEAD
  git -C site remote set-url origin ../courier/ship3.bundle
  git -C site fetch -q origin
  git -C site merge -q --ff-only
  printf 'the swap\n' > site/swap.md
fi
