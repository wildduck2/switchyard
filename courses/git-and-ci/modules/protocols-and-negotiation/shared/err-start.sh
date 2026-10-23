# A bare server with a branch meant to stay out of the advertisement, a clone with work of its own
# and a remote pointing at a port nothing listens on, plus two wrappers that end a transfer early:
# one stops after the advertisement, one stops in the middle of the pack.
# ERR_DIR is the working folder; srv.git is the server and work is the clone.
set -eu
: "${ERR_DIR:=/home/learner/lab/protocols-and-negotiation/errors}"
if [ -d "$ERR_DIR" ]; then
  exit 0
fi
mkdir -p "$ERR_DIR"
cd "$ERR_DIR"
export GIT_AUTHOR_NAME=Yard GIT_AUTHOR_EMAIL=yard@example.invalid
export GIT_COMMITTER_NAME=Yard GIT_COMMITTER_EMAIL=yard@example.invalid
git init -q -b main --bare srv.git
git init -q -b main seed
cd seed
n=1
while [ "$n" -le 4 ]; do
  printf 'entry %s\n' "$n" > "entry$n.md"
  git add "entry$n.md"
  GIT_AUTHOR_DATE="2026-09-0${n}T07:00:00+00:00" GIT_COMMITTER_DATE="2026-09-0${n}T07:00:00+00:00" \
    git commit -q -m "yard: entry $n"
  n=$((n + 1))
done
GIT_COMMITTER_DATE="2026-09-04T07:30:00+00:00" git tag -a v1 -m "yard: release one"
# a branch the server will later be told not to advertise
git switch -q -c internal
printf 'the rota\n' > rota.md
git add rota.md
GIT_AUTHOR_DATE="2026-09-05T07:00:00+00:00" GIT_COMMITTER_DATE="2026-09-05T07:00:00+00:00" \
  git commit -q -m "yard: the rota"
git switch -q main
git push -q ../srv.git main internal v1
cd "$ERR_DIR"
rm -rf seed
git clone -q srv.git work
cd work
# one commit of its own to push, and a branch behind the server for a refused push
printf 'entry 5\n' > entry5.md
git add entry5.md
GIT_AUTHOR_DATE="2026-09-06T07:00:00+00:00" GIT_COMMITTER_DATE="2026-09-06T07:00:00+00:00" \
  git commit -q -m "yard: entry 5"
git branch behind origin/main~1
# a second remote with an address that cannot answer: nothing listens on this port
git remote add upstream ssh://127.0.0.1:2244/srv.git
cd "$ERR_DIR"
mkdir -p bin
# a server command that answers the advertisement and then stops, as a link dropped early does
cat > bin/drop-upload-pack <<'SH'
#!/bin/sh
git upload-pack --advertise-refs "$@"
SH
# and one that stops in the middle of the pack
cat > bin/cut-upload-pack <<'SH'
#!/bin/sh
exec python3 "$(dirname "$0")/cut.py" "$@"
SH
cat > bin/cut.py <<'PY'
# Forward what git upload-pack says until the pack has started, then stop short, the way a
# connection lost in the middle of a transfer does.
import os
import subprocess
import sys

server = subprocess.Popen(["git", "upload-pack"] + sys.argv[1:], stdout=subprocess.PIPE)
out = sys.stdout.buffer
window = b""
left = -1
while True:
    byte = server.stdout.read(1)
    if not byte:
        break
    out.write(byte)
    out.flush()
    if left > 0:
        left -= 1
        if left == 0:
            break
    elif left < 0:
        window = (window + byte)[-4:]
        if window == b"PACK":
            left = 300
server.kill()
os._exit(1)
PY
chmod +x bin/drop-upload-pack bin/cut-upload-pack
