# A machine with two bare repositories under one folder and nothing clever in front of them: the
# dumb protocol needs no Git on the server at all, only a web server that hands out files. Here that
# web server is Python's own, python3 -m http.server, which serves a folder and logs a line per
# request; a real host would use Apache or nginx with directory listings and no CGI.
# DUMB_DIR is the learner's working folder. It holds the server's log, so a reset takes the server
# with it. The repositories are /srv/git/<the last part of DUMB_DIR>, owned by the learner: yard.git
# carries main and the tag v1, attic.git carries one commit of its own.
# DUMB_SHAPE decides what is running and what the clients can discover:
#   stopped   nothing is listening, and neither repository has the listing a dumb client reads
#   informed  the server is up on DUMB_PORT and git update-server-info has been run in both, so both
#             can be cloned, and yard.git holds its objects loose, one file each
#   stale     the server is up and both listings were written, and then one more commit was pushed
#             into yard.git without refreshing it, so the listing names the commit before it
#   pending   the server is up and both listings were written, and the folder also holds work, a
#             clone made over the server with one commit in it that has not been pushed anywhere
# DUMB_PORT is the port the server listens on, 8085 unless a task asks for another. Python's HTTP
# server sets SO_REUSEADDR for itself, so a restart on the same port never has to wait.
# The dates and the identities of the commits are fixed, so every commit has the same hash for
# everybody. An existing working folder is left alone, so pressing the setup button twice cannot
# rebuild a server under a solution.
set -eu
: "${DUMB_DIR:=/home/learner/lab/hosting-and-transports/dumb}"
: "${DUMB_SHAPE:=stopped}"
: "${DUMB_PORT:=8085}"
SRV="/srv/git/$(basename "$DUMB_DIR")"
if [ -d "$DUMB_DIR" ]; then
  exit 0
fi

# a server another lesson left running answers for repositories this one has replaced. The node runs
# no other Python program, so the process name is enough to find it
pkill -x python3 || true

sudo mkdir -p /srv/git
sudo rm -rf "$SRV"
sudo mkdir -p "$SRV"
sudo chown learner:learner "$SRV"
git init -q --bare -b main "$SRV/yard.git"
git init -q --bare -b main "$SRV/attic.git"

mkdir -p "$DUMB_DIR"
cd "$DUMB_DIR"
git init -q -b main seed
git -C seed config set --local user.name 'Day Baker'
git -C seed config set --local user.email day@example.com
cd "$DUMB_DIR/seed"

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

git push -q "$SRV/yard.git" main v1

# a history of its own, so that the second repository is a second repository and not a branch of the
# first one
git switch -q --orphan attic
printf 'The old books are in the attic.\n' > attic.md
git add attic.md
GIT_AUTHOR_DATE='2026-09-19T07:00:00+00:00' GIT_COMMITTER_DATE='2026-09-19T07:00:00+00:00' \
  git commit -q -m 'Note where the old books are'
git push -q "$SRV/attic.git" attic:main
git switch -q main

cd "$DUMB_DIR"
if [ "$DUMB_SHAPE" = stopped ]; then
  rm -rf seed
  exit 0
fi

# what a dumb client reads instead of asking a program: info/refs beside the refs, and
# objects/info/packs beside the objects
git -C "$SRV/yard.git" update-server-info
git -C "$SRV/attic.git" update-server-info

python3 -m http.server "$DUMB_PORT" --bind 127.0.0.1 --directory "$SRV" \
  > "$DUMB_DIR/dumb.log" 2>&1 &
# the port, not a wait of so many seconds: a loaded machine takes longer to listen. The filter asks
# about this exact port, so a listener on a port whose number merely starts the same cannot answer
# for it
until ss -ltn "sport = :$DUMB_PORT" | tail -n +2 | grep -q .; do :; done

if [ "$DUMB_SHAPE" = stale ]; then
  # the commit that makes the listing wrong. It goes in over the filesystem, the way a dumb server is
  # fed, and nothing refreshes info/refs afterwards
  printf 'Compost goes out on Thursday.\n' >> "$DUMB_DIR/seed/yard.md"
  GIT_AUTHOR_DATE='2026-09-24T07:00:00+00:00' GIT_COMMITTER_DATE='2026-09-24T07:00:00+00:00' \
    git -C "$DUMB_DIR/seed" commit -q -a -m 'Note the compost day'
  git -C "$DUMB_DIR/seed" push -q "$SRV/yard.git" main
fi

if [ "$DUMB_SHAPE" = pending ]; then
  # a clone made the way a learner would make it, over the server this setup just started. Its origin
  # can only be read from, so it is given a second remote, srv, that writes straight to the folder
  git clone -q "http://127.0.0.1:$DUMB_PORT/yard.git" "$DUMB_DIR/work"
  git -C "$DUMB_DIR/work" remote add srv "$SRV/yard.git"
  git -C "$DUMB_DIR/work" config set --local user.name 'Day Baker'
  git -C "$DUMB_DIR/work" config set --local user.email day@example.com
  printf 'Compost goes out on Thursday.\n' >> "$DUMB_DIR/work/yard.md"
  GIT_AUTHOR_DATE='2026-09-24T07:00:00+00:00' GIT_COMMITTER_DATE='2026-09-24T07:00:00+00:00' \
    git -C "$DUMB_DIR/work" commit -q -a -m 'Note the compost day'
fi

rm -rf "$DUMB_DIR/seed"
