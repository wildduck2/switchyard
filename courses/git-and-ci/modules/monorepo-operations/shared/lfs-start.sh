# A repository whose large files are kept out of the Git object store, and a folder that stands in
# for a Git LFS server.
# LFS_DIR is the learner's working folder. It holds book, a repository with one ordinary commit and
# two large files waiting to be tracked; yard.git, an empty bare repository to push to; store, the
# folder that holds the large objects; and policy/yard-lfs-store, a transfer agent that moves
# objects between a repository and that folder.
# The large files are generated line by line rather than taken from a random source, so the oid
# every learner sees is the same one printed in the lesson.
# LFS_STAGE decides how far the setup goes. base, the default, stops with nothing tracked.
# committed installs LFS in book, tracks both files and commits them. pushed carries on and wires
# up the agent and pushes. holed goes one step further and moves one object out of the store into
# backup, leaving a repository whose history is complete and whose bytes are not.
# Nothing here goes near a network: the remote is a path on this machine and the agent copies files.
# The commit has a fixed date, identity and content, so every hash is the same for everybody.
# An existing working folder is left alone, so pressing the setup button twice cannot rebuild a
# repository under a solution.
set -eu
: "${LFS_DIR:=/home/learner/lab/monorepo-operations/lfs}"
: "${LFS_STAGE:=base}"
if [ -d "$LFS_DIR" ]; then
  exit 0
fi

mkdir -p "$LFS_DIR/policy" "$LFS_DIR/store" "$LFS_DIR/backup"
cd "$LFS_DIR"

cat > policy/yard-lfs-store <<'AGENT'
#!/usr/bin/env python3
"""A Git LFS transfer agent that keeps its objects in a folder on this machine.

Git LFS talks to a custom transfer agent in JSON, one message per line on standard input, and reads
the answers the same way on standard output. The whole protocol is four messages:

  init       once at the start, saying whether this run uploads or downloads. Answer with {}.
  upload     here is a file, store it under this oid. Answer with a complete event.
  download   fetch this oid and name the file you put it in.
  terminate  stop.

The folder to use is the first argument. Nothing here opens a socket: an object is a file named
after its oid, copied in on the way up and copied out on the way down.
"""

import json
import os
import shutil
import sys
import tempfile

store = sys.argv[1]
spool = None


def answer(message):
    sys.stdout.write(json.dumps(message) + "\n")
    sys.stdout.flush()


for line in sys.stdin:
    line = line.strip()
    if not line:
        continue
    message = json.loads(line)
    event = message.get("event")
    if event == "init":
        os.makedirs(store, exist_ok=True)
        spool = tempfile.mkdtemp(prefix="yard-lfs-")
        answer({})
    elif event == "upload":
        shutil.copyfile(message["path"], os.path.join(store, message["oid"]))
        answer({"event": "complete", "oid": message["oid"]})
    elif event == "download":
        source = os.path.join(store, message["oid"])
        if not os.path.exists(source):
            answer({"event": "complete", "oid": message["oid"],
                    "error": {"code": 2, "message": "not in the yard store"}})
            continue
        target = os.path.join(spool, message["oid"])
        shutil.copyfile(source, target)
        answer({"event": "complete", "oid": message["oid"], "path": target})
    elif event == "terminate":
        break
AGENT
chmod 755 policy/yard-lfs-store

git init -q --bare -b main yard.git

git init -q -b main book
cd "$LFS_DIR/book"
git config set --local user.name 'Day Baker'
git config set --local user.email day@yard.example

printf '%s\n' 'The yard book.' 'The photograph and the plan live beside it.' > README.md
printf '%s\n' 'Bread at six, pastry at seven.' > rota.md
git add README.md rota.md
GIT_AUTHOR_DATE='2026-09-01T07:00:00+00:00' GIT_COMMITTER_DATE='2026-09-01T07:00:00+00:00' \
  git commit -q -m 'book: the opening page'

# The two large files. They are text so that the bytes, and therefore the oid, are the same
# everywhere; LFS does not care what is inside them.
i=1
while [ $i -le 3000 ]; do
  printf 'row %05d of the yard photograph\n' "$i"
  i=$((i + 1))
done > photo.bin
i=1
while [ $i -le 1500 ]; do
  printf 'row %05d of the plan\n' "$i"
  i=$((i + 1))
done > plan.bin

if [ "$LFS_STAGE" = "base" ]; then
  exit 0
fi

git lfs install --local >/dev/null
git lfs track '*.bin' >/dev/null
git add .gitattributes photo.bin plan.bin
GIT_AUTHOR_DATE='2026-09-02T07:00:00+00:00' GIT_COMMITTER_DATE='2026-09-02T07:00:00+00:00' \
  git commit -q -m 'book: the photograph and the plan'

if [ "$LFS_STAGE" = "committed" ]; then
  exit 0
fi

git remote add origin "$LFS_DIR/yard.git"
git config set lfs.standalonetransferagent yard
git config set lfs.customtransfer.yard.path "$LFS_DIR/policy/yard-lfs-store"
git config set lfs.customtransfer.yard.args "$LFS_DIR/store"
git push -q -u origin main >/dev/null 2>&1

if [ "$LFS_STAGE" = "pushed" ]; then
  exit 0
fi

# holed: the history is complete, the bytes of the photograph are not. The object is moved rather
# than deleted, so the lab has something to restore from.
oid=$(git lfs ls-files --long | awk '$3 == "photo.bin" { print $1 }')
mv "$LFS_DIR/store/$oid" "$LFS_DIR/backup/$oid"
