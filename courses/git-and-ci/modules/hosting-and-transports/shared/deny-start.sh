# A server repository and a clone of it, set up the way a new bare repository really is: no reflog,
# and nothing refused. Everything this lesson does to protect it, the lesson does.
# DENY_DIR is the learner's working folder. The server repository is
# /srv/git/<the last part of DENY_DIR>/yard.git, owned by the learner, with main at three commits and
# specials branched off the second one, so that a rewrite of main's tip leaves nothing pointing at the
# commit it replaced. The clone is work.
# DENY_SHAPE decides what has already happened to it:
#   plain      nothing has; the repository has both branches and no reflog
#   rewritten  the reflog is on and somebody has force-pushed over main's tip, so the commit that was
#              there is in the reflog and nowhere else
#   lost       a backup bundle of everything sits in the working folder as yard-backup.bundle, and
#              then specials was deleted on the server
# The dates and the identities of the commits are fixed, so every commit has the same hash for
# everybody. An existing working folder is left alone, so pressing the setup button twice cannot
# rebuild a server under a solution.
set -eu
: "${DENY_DIR:=/home/learner/lab/hosting-and-transports/deny}"
: "${DENY_SHAPE:=plain}"
SRV="/srv/git/$(basename "$DENY_DIR")"
if [ -d "$DENY_DIR" ]; then
  exit 0
fi

sudo mkdir -p /srv/git
sudo rm -rf "$SRV"
sudo mkdir -p "$SRV"
sudo chown learner:learner "$SRV"
git init -q --bare -b main "$SRV/yard.git"

mkdir -p "$DENY_DIR"
cd "$DENY_DIR"
git init -q -b main seed
git -C seed config set --local user.name 'Day Baker'
git -C seed config set --local user.email day@example.com
cd "$DENY_DIR/seed"

printf 'The yard opens at five.\n' > yard.md
git add yard.md
GIT_AUTHOR_DATE='2026-09-20T07:00:00+00:00' GIT_COMMITTER_DATE='2026-09-20T07:00:00+00:00' \
  git commit -q -m 'Start the yard book'

printf 'Deck oven: 40 minutes\n' > oven.md
git add oven.md
GIT_AUTHOR_DATE='2026-09-21T07:00:00+00:00' GIT_COMMITTER_DATE='2026-09-21T07:00:00+00:00' \
  git commit -q -m 'Add the oven list'

# the branch leaves main here, so nothing but main's own tip holds the commit that follows
git switch -q -c specials
printf 'Monday: rye\n' > specials.md
git add specials.md
GIT_AUTHOR_DATE='2026-09-23T07:00:00+00:00' GIT_COMMITTER_DATE='2026-09-23T07:00:00+00:00' \
  git commit -q -m 'Start the specials board'

git switch -q main
printf 'The yard opens at five.\nThe gate is locked at nine.\n' > yard.md
GIT_AUTHOR_DATE='2026-09-22T07:00:00+00:00' GIT_COMMITTER_DATE='2026-09-22T07:00:00+00:00' \
  git commit -q -a -m 'Note the gate hour'

git push -q "$SRV/yard.git" main specials
cd "$DENY_DIR"
rm -rf seed

if [ "$DENY_SHAPE" = rewritten ]; then
  # the reflog is on, so the force-push that follows leaves a record of what main pointed at
  git -C "$SRV/yard.git" config set core.logAllRefUpdates true
  git clone -q "$SRV/yard.git" scratch
  git -C scratch config set --local user.name 'Night Baker'
  git -C scratch config set --local user.email night@example.com
  printf 'The yard opens at five.\nThe gate is locked at ten.\n' > scratch/yard.md
  GIT_AUTHOR_DATE='2026-09-26T07:00:00+00:00' GIT_COMMITTER_DATE='2026-09-26T07:00:00+00:00' \
    git -C scratch commit -q -a --amend -m 'Note the wrong gate hour'
  git -C scratch push -q --force origin main
  rm -rf scratch
fi

if [ "$DENY_SHAPE" = lost ]; then
  # the backup is made while everything is still there, which is the only time a backup can be made
  git -C "$SRV/yard.git" bundle create "$DENY_DIR/yard-backup.bundle" --all 2>/dev/null
  git -C "$SRV/yard.git" update-ref -d refs/heads/specials
fi

git clone -q "$SRV/yard.git" "$DENY_DIR/work"
git -C "$DENY_DIR/work" config set --local user.name 'Day Baker'
git -C "$DENY_DIR/work" config set --local user.email day@example.com
