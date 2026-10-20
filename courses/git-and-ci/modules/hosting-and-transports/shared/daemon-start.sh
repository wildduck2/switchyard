# A machine with two bare repositories to serve and nothing serving them yet. The repositories are
# /srv/git/<the last part of DAEMON_DIR>, owned by the learner: the Git daemon runs as whoever
# started it and needs no privileges, because the port it listens on is above 1024.
# DAEMON_DIR is the learner's working folder, where the daemon's pid file goes, so a reset takes it
# with it. yard.git carries main, specials and the tag v1; attic.git carries one commit.
# DAEMON_SHAPE decides what is running:
#   stopped   nothing is listening
#   noexport  a daemon on DAEMON_PORT with a base path and informative errors, and no --export-all:
#             every repository is refused until it is marked as exportable
#   wideopen  a daemon with --export-all and no --listen, so it answers on every address of the
#             machine rather than on the loopback address alone
# DAEMON_PORT is the port the shapes above listen on, 9418 unless a task asks for another. The
# daemons here are started with --reuseaddr, so a port that has just carried a connection can be
# bound again at once instead of waiting for the kernel's TIME-WAIT entries to expire.
# The dates and the identities of the commits are fixed, so every commit has the same hash for
# everybody. An existing working folder is left alone, so pressing the setup button twice cannot
# rebuild a server under a solution.
set -eu
: "${DAEMON_DIR:=/home/learner/lab/hosting-and-transports/daemon}"
: "${DAEMON_SHAPE:=stopped}"
: "${DAEMON_PORT:=9418}"
SRV="/srv/git/$(basename "$DAEMON_DIR")"
if [ -d "$DAEMON_DIR" ]; then
  exit 0
fi

# a daemon another lesson left running answers for repositories this one has replaced
pkill -x git-daemon || true

sudo mkdir -p /srv/git
sudo rm -rf "$SRV"
sudo mkdir -p "$SRV"
sudo chown learner:learner "$SRV"
git init -q --bare -b main "$SRV/yard.git"
git init -q --bare -b main "$SRV/attic.git"

mkdir -p "$DAEMON_DIR"
cd "$DAEMON_DIR"
# the history, built in a repository that is thrown away: what the lesson works with is a clone it
# makes over the network, not a copy of the server's own files
git init -q -b main seed
git -C seed config set --local user.name 'Day Baker'
git -C seed config set --local user.email day@example.com
cd "$DAEMON_DIR/seed"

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
git switch -q main

git push -q "$SRV/yard.git" main specials v1

printf 'The old books are in the attic.\n' > attic.md
git add attic.md
GIT_AUTHOR_DATE='2026-09-19T07:00:00+00:00' GIT_COMMITTER_DATE='2026-09-19T07:00:00+00:00' \
  git commit -q -m 'Note where the old books are'
git push -q "$SRV/attic.git" main

cd "$DAEMON_DIR"
rm -rf seed
# the marker files a daemon without --export-all goes by. They are removed rather than assumed
# absent, so a rebuilt lab starts where the lesson says it does
rm -f "$SRV/yard.git/git-daemon-export-ok" "$SRV/attic.git/git-daemon-export-ok"

if [ "$DAEMON_SHAPE" = stopped ]; then
  exit 0
fi

if [ "$DAEMON_SHAPE" = noexport ]; then
  git daemon --detach --reuseaddr --pid-file="$DAEMON_DIR/daemon.pid" --listen=127.0.0.1 \
    --port="$DAEMON_PORT" --base-path="$SRV" --informative-errors
else
  git daemon --detach --reuseaddr --pid-file="$DAEMON_DIR/daemon.pid" \
    --port="$DAEMON_PORT" --base-path="$SRV" --export-all --informative-errors
fi
# the port, not a wait of so many seconds: a loaded machine takes longer to listen
until ss -ltn | grep -q ":$DAEMON_PORT"; do :; done
