# A depot of bundles cut from the same history as it grew: a complete one taken at entry 2,
# two incrementals that carry it to entry 6, the same complete history in both bundle
# versions, and one v3 bundle whose capability line has been tampered with by hand.
# CHAIN_DIR is the working folder; yard is the repository the bundles were cut from.
set -eu
: "${CHAIN_DIR:=/home/learner/lab/bundles-and-backups/chain}"
if [ -d "$CHAIN_DIR" ]; then
  exit 0
fi
mkdir -p "$CHAIN_DIR/depot"
cd "$CHAIN_DIR"
export GIT_AUTHOR_NAME=Yard GIT_AUTHOR_EMAIL=yard@example.invalid
export GIT_COMMITTER_NAME=Yard GIT_COMMITTER_EMAIL=yard@example.invalid
git init -q -b main yard
cd yard
git config set user.name Yard
git config set user.email yard@example.invalid
n=1
while [ "$n" -le 6 ]; do
  printf 'entry %s\n' "$n" > "entry$n.md"
  git add "entry$n.md"
  GIT_AUTHOR_DATE="2026-09-0${n}T07:00:00+00:00" GIT_COMMITTER_DATE="2026-09-0${n}T07:00:00+00:00" \
    git commit -q -m "yard: entry $n"
  if [ "$n" -eq 2 ]; then
    GIT_AUTHOR_DATE="2026-09-02T07:30:00+00:00" GIT_COMMITTER_DATE="2026-09-02T07:30:00+00:00" \
      git tag -a v1 -m "yard: the first two"
    git bundle create -q ../depot/full.bundle --all
    two=$(git rev-parse main)
  fi
  if [ "$n" -eq 4 ]; then
    git bundle create -q ../depot/inc1.bundle "$two..main"
    four=$(git rev-parse main)
  fi
  if [ "$n" -eq 6 ]; then
    git bundle create -q ../depot/inc2.bundle "$four..main"
  fi
  n=$((n + 1))
done
git bundle create -q ../depot/allv2.bundle --all
git bundle create -q --version=3 ../depot/allv3.bundle --all
cd ..
# somebody edited a copy of the v3 bundle and left a capability this Git has never heard of
python3 - "$CHAIN_DIR/depot" <<'PY'
import sys
d = sys.argv[1]
b = open(d + "/allv3.bundle", "rb").read()
b = b.replace(b"@object-format=sha1\n", b"@frobnicate=yes\n", 1)
open(d + "/odd.bundle", "wb").write(b)
PY
