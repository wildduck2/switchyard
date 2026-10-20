# A bare repository that refuses some of what is pushed at it, so that push refspecs can be tried
# against a server with an opinion. PUSH_DIR is the folder: PUSH_DIR/yard.git is the server and
# PUSH_DIR/day is the clone. The server has an update hook that rejects any branch under wip/;
# everything else is accepted.
# The clone has main (level with the server), two branches that have never been pushed — specials
# and wip/experiment — an annotated tag v2 and a lightweight tag scratch, neither of them pushed.
# PUSH_SHAPE decides what else the server has:
#   plain  nothing beyond main and the v1 tag
#   extra  two more branches, board and old-sale, which the clone also has remote-tracking refs for
# The dates and the identities are fixed, so every commit has the same hash for everybody; the
# identities are --local, so a learner who has configured none still gets commits and their --global
# settings are untouched. An existing clone is left alone, so pressing the setup button twice cannot
# rebuild it under a solution.
set -eu
: "${PUSH_DIR:=/home/learner/lab/remotes-and-collaboration/pushing}"
: "${PUSH_SHAPE:=plain}"
if [ -d "$PUSH_DIR/day/.git" ]; then
  exit 0
fi
mkdir -p "$PUSH_DIR"
cd "$PUSH_DIR"
rm -rf yard.git day
git init -q --bare -b main yard.git
cat > yard.git/hooks/update <<'HOOK'
#!/bin/sh
# Called once per ref being updated, with the ref name, the old value and the new value.
# A non-zero exit rejects that one ref; the rest of the push still lands unless --atomic is used.
ref=$1
case "$ref" in
  refs/heads/wip/*)
    echo "branches under wip/ are not accepted on this server" >&2
    exit 1
    ;;
esac
exit 0
HOOK
chmod +x yard.git/hooks/update

git clone -q "file://$PUSH_DIR/yard.git" day 2>/dev/null
git -C day config set --local user.name 'Day Baker'
git -C day config set --local user.email day@example.com
cd "$PUSH_DIR/day"

printf 'The yard opens at five.\n' > yard.md
git add yard.md
GIT_AUTHOR_DATE='2026-09-20T07:00:00+00:00' GIT_COMMITTER_DATE='2026-09-20T07:00:00+00:00' \
  git commit -q -m 'Start the yard book'

printf 'Deck oven: 40 minutes\n' > oven.md
git add oven.md
GIT_AUTHOR_DATE='2026-09-21T07:00:00+00:00' GIT_COMMITTER_DATE='2026-09-21T07:00:00+00:00' \
  git commit -q -m 'Add the oven list'
GIT_COMMITTER_DATE='2026-09-21T07:05:00+00:00' git tag -a v1 -m 'First full week'

printf 'The yard opens at five.\nThe gate is locked at nine.\n' > yard.md
GIT_AUTHOR_DATE='2026-09-22T07:00:00+00:00' GIT_COMMITTER_DATE='2026-09-22T07:00:00+00:00' \
  git commit -q -a -m 'Note the gate hour'
git push -q -u origin main
git push -q origin v1

GIT_COMMITTER_DATE='2026-09-22T07:05:00+00:00' git tag -a v2 -m 'The gate hour'
git tag scratch

git switch -q -c specials
printf 'Monday: rye\n' > specials.md
git add specials.md
GIT_AUTHOR_DATE='2026-09-23T07:00:00+00:00' GIT_COMMITTER_DATE='2026-09-23T07:00:00+00:00' \
  git commit -q -m 'Start the specials board'

git switch -q main
git switch -q -c wip/experiment
printf 'Trying a longer prove.\n' > experiment.md
git add experiment.md
GIT_AUTHOR_DATE='2026-09-24T07:00:00+00:00' GIT_COMMITTER_DATE='2026-09-24T07:00:00+00:00' \
  git commit -q -m 'Try a longer prove'

git switch -q main

if [ "$PUSH_SHAPE" = extra ]; then
  git push -q origin main:refs/heads/board
  git push -q origin main:refs/heads/old-sale
  git fetch -q
fi
