# A machine set up the way a small team's Git host is: a group that owns the repositories, two
# accounts in that group, one account outside it, and a directory under /srv/git for the bare
# repositories.
# BARE_DIR is the learner's working folder and holds work, an ordinary repository with some history.
# The server directory is /srv/git/<the last part of BARE_DIR>, so every task gets a server of its
# own. The server directory and the repositories in it belong to root with the group yardteam:
# administering them takes sudo, and members of the group can push into them.
# BARE_SHAPE decides what the server has:
#   served  yard.git, made with git init --bare --shared=group, carrying main, specials, the v1 tag
#           and a proposal under refs/review/1, with work pointing at it as origin
#   empty   no repository yet: the server directory is there and nothing else
#   tight   yard.git made with a plain git init --bare, so the group cannot write to it
# The accounts are baker and cook, both in yardteam, and visitor, who is in neither. Creating
# accounts needs root, which is why this script uses sudo for that and for the /srv/git parent;
# everything else runs as the learner. The dates and the identities are fixed, so every commit has
# the same hash for everybody; the identities in work are --local, so a learner who has configured
# none still gets commits and their --global settings are untouched. An existing working folder is
# left alone, so pressing the setup button twice cannot rebuild a server under a solution.
set -eu
: "${BARE_DIR:=/home/learner/lab/hosting-and-transports/sharing}"
: "${BARE_SHAPE:=served}"
SRV="/srv/git/$(basename "$BARE_DIR")"
if [ -d "$BARE_DIR" ]; then
  exit 0
fi

sudo groupadd -f yardteam
for u in baker cook visitor; do
  id "$u" >/dev/null 2>&1 || sudo useradd -m -s /bin/sh "$u"
done
sudo usermod -aG yardteam baker
sudo usermod -aG yardteam cook
sudo -H -u baker git config set --global user.name 'Bea Baker'
sudo -H -u baker git config set --global user.email baker@example.com
sudo -H -u cook git config set --global user.name 'Cal Cook'
sudo -H -u cook git config set --global user.email cook@example.com
sudo -H -u visitor git config set --global user.name 'Val Visitor'
sudo -H -u visitor git config set --global user.email visitor@example.com

sudo mkdir -p /srv/git
sudo chgrp yardteam /srv/git
sudo chmod 2775 /srv/git
sudo rm -rf "$SRV"
sudo mkdir -p "$SRV"
sudo chgrp yardteam "$SRV"
sudo chmod 2775 "$SRV"
git config set --global --append safe.directory "$SRV/yard.git"
# Each account's exception for this one path is cleared, so a rebuilt lab starts where the lesson
# says it does: with the other accounts refusing to touch a repository they do not own.
for u in baker cook visitor; do
  sudo -H -u "$u" git config unset --global --fixed-value --value "$SRV/yard.git" safe.directory || true
done

mkdir -p "$BARE_DIR"
cd "$BARE_DIR"
git init -q -b main work
git -C work config set --local user.name 'Day Baker'
git -C work config set --local user.email day@example.com
cd "$BARE_DIR/work"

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

git switch -q -c specials
printf 'Monday: rye\n' > specials.md
git add specials.md
GIT_AUTHOR_DATE='2026-09-23T07:00:00+00:00' GIT_COMMITTER_DATE='2026-09-23T07:00:00+00:00' \
  git commit -q -m 'Start the specials board'

git switch -q --detach main
printf 'The yard opens at five.\nThe gate is locked at nine.\nCompost goes out on Thursday.\n' > yard.md
GIT_AUTHOR_DATE='2026-09-24T07:00:00+00:00' GIT_COMMITTER_DATE='2026-09-24T07:00:00+00:00' \
  git commit -q -a -m 'Note the compost day'
git update-ref refs/review/1 HEAD
git switch -q main

if [ "$BARE_SHAPE" = empty ]; then
  exit 0
fi

if [ "$BARE_SHAPE" = tight ]; then
  sudo git init -q --bare -b main "$SRV/yard.git"
else
  sudo git init -q --bare --shared=group -b main "$SRV/yard.git"
  sudo chgrp -R yardteam "$SRV/yard.git"
  sudo find "$SRV/yard.git" -type d -exec chmod 2775 {} +
fi
git remote add origin "$SRV/yard.git"
sudo git -C "$BARE_DIR/work" push -q origin main
sudo git -C "$BARE_DIR/work" push -q origin specials
sudo git -C "$BARE_DIR/work" push -q origin v1
sudo git -C "$BARE_DIR/work" push -q origin refs/review/1:refs/review/1
sudo chown -R learner:learner "$BARE_DIR/work"
git fetch -q origin
git branch -q --set-upstream-to=origin/main main
