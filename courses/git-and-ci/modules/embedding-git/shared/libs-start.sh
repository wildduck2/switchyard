set -eu
: "${LIBS_DIR:=/home/learner/lab/embedding-git/libraries}"
if [ -d "$LIBS_DIR" ]; then exit 0; fi
mkdir -p "$LIBS_DIR"
cd "$LIBS_DIR"

export GIT_AUTHOR_NAME="J Lerner"
export GIT_AUTHOR_EMAIL="jl@example.invalid"
export GIT_COMMITTER_NAME="J Lerner"
export GIT_COMMITTER_EMAIL="jl@example.invalid"
WHEN="2026-09-10T09:00:00 +0000"

seed() {
    printf 'alpha\nbeta\ngamma\n' > "$1/core.txt"
    git -C "$1" add core.txt
    GIT_AUTHOR_DATE="$WHEN" GIT_COMMITTER_DATE="$WHEN" \
        git -C "$1" commit -q -m "the first import"
}

git init -q -b main plain
seed plain

git init -q -b main --object-format=sha256 sha256
seed sha256

git init -q -b main --ref-format=reftable reftable
seed reftable

git init -q -b main worktree-config
seed worktree-config
git -C worktree-config config set core.repositoryformatversion 1
git -C worktree-config config set extensions.worktreeConfig true

git init -q -b main partial-clone
seed partial-clone
git -C partial-clone config set core.repositoryformatversion 1
git -C partial-clone config set extensions.partialClone origin

git init -q -b main invented
seed invented
git -C invented config set core.repositoryformatversion 1
git -C invented config set extensions.inventedByUs true

mkdir -p tools

cat > tools/open-it.py <<'PY'
"""Open each repository with Dulwich and report what happens."""

import sys

from dulwich.repo import Repo, UnsupportedExtension


def verdict(path):
    try:
        with Repo(path) as repo:
            refs = repo.refs
            head = repo.refs[b"HEAD"].decode()
            return "opened  refs=%-22s head=%s" % (type(refs).__name__, head)
    except UnsupportedExtension as unsupported:
        return "refused UnsupportedExtension: %s" % unsupported.extension
    except KeyError as missing:
        return "opened  but no HEAD: %s" % missing
    except Exception as other:
        return "refused %s: %s" % (type(other).__name__, other)


for path in sys.argv[1:]:
    print("%-16s %s" % (path, verdict(path)))
PY

cat > tools/gate.py <<'PY'
"""Decide, before opening anything, whether the library may be used."""

import os
import sys

from dulwich.config import ConfigFile

UNDERSTOOD = {
    b"objectformat": {b"sha1", b"sha256"},
    b"refstorage": {b"reftable"},
    b"worktreeconfig": None,
}


def inspect(path):
    config = ConfigFile.from_path(os.path.join(path, ".git", "config"))
    version = config.get((b"core",), b"repositoryformatversion")
    if version != b"1":
        return "library: version %s consults no extensions" % version.decode()
    for name, value in config.items((b"extensions",)):
        key = name.lower()
        if key not in UNDERSTOOD:
            return "subprocess: extensions.%s is not understood" % name.decode()
        allowed = UNDERSTOOD[key]
        if allowed is not None and value.lower() not in allowed:
            return "subprocess: extensions.%s = %s is not understood" % (
                name.decode(),
                value.decode(),
            )
    return "library: every extension is understood"


for path in sys.argv[1:]:
    print("%-16s %s" % (path, inspect(path)))
PY

mkdir -p tools/counting
cat > tools/counting/git <<'SHIM'
#!/bin/sh
echo one >> "$GIT_CALL_COUNTER"
exec /usr/bin/git "$@"
SHIM
chmod +x tools/counting/git

cat > tools/bench.sh <<'BENCH'
# Three shapes for the same hundred questions.
cd "$1"
N=100

S=$(date +%s%N)
i=0
while [ $i -lt $N ]; do git cat-file -e HEAD^{commit}; i=$((i+1)); done
E=$(date +%s%N)
echo "one process per question  $(( (E-S)/1000000 )) ms"

S=$(date +%s%N)
i=0
while [ $i -lt $N ]; do echo HEAD; i=$((i+1)); done | git cat-file --batch-check > /dev/null
E=$(date +%s%N)
echo "one batch process         $(( (E-S)/1000000 )) ms"

S=$(date +%s%N)
python3 -c "
from dulwich.repo import Repo
with Repo('.') as repo:
    head = repo.head()
    for _ in range($N):
        repo[head]
"
E=$(date +%s%N)
echo "one library process       $(( (E-S)/1000000 )) ms"
BENCH

chmod a+r tools/open-it.py tools/gate.py tools/bench.sh
