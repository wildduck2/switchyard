set -eu
: "${DULWICH_DIR:=/home/learner/lab/embedding-git/dulwich}"
if [ -d "$DULWICH_DIR" ]; then exit 0; fi

mkdir -p "$DULWICH_DIR/tools"
cd "$DULWICH_DIR"

cat > tools/inspect-repo.py <<'PY'
"""Open a repository with Dulwich and read what Git would read."""

import sys

from dulwich.repo import Repo

with Repo(sys.argv[1]) as r:
    head = r.head()
    print("HEAD           ", head.decode())
    for name, sha in sorted(r.get_refs().items()):
        print("ref            ", name.decode(), sha.decode()[:12])

    commit = r[head]
    print("object type    ", commit.type_name.decode())
    print("tree           ", commit.tree.decode())
    print("parents        ", [p.decode()[:12] for p in commit.parents])
    print("author         ", commit.author.decode())
    print("author time    ", commit.author_time, "zone", commit.author_timezone)
    print("message        ", repr(commit.message))
PY

cat > tools/walk-tree.py <<'PY'
"""Walk a tree object, and read a blob out of it."""

import sys

from dulwich.repo import Repo

with Repo(sys.argv[1]) as r:
    tree = r[r[r.head()].tree]
    for entry in tree.items():
        print("%s %-12s %s" % (oct(entry.mode)[2:], entry.path.decode(), entry.sha.decode()))

    mode, sha = tree[b"core.txt"]
    print()
    print("core.txt is blob", sha.decode())
    print("its bytes:", repr(r[sha].data))
    print("objects in the store:", len(list(r.object_store)))
PY

cat > tools/write-commit.py <<'PY'
"""Write a blob, a tree and a commit by hand, and move the branch."""

import sys

from dulwich.objects import Blob, Commit, Tree
from dulwich.repo import Repo

WHEN = 1789117200          # a fixed timestamp, so the ids below are yours too
WHO = b"J Lerner <jl@example.invalid>"

with Repo(sys.argv[1]) as r:
    blob = Blob.from_string(b"alpha\nbeta\ngamma\n")
    r.object_store.add_object(blob)
    print("blob  ", blob.id.decode())

    tree = Tree()
    for entry in r[r[r.head()].tree].items():
        tree.add(entry.path, entry.mode, entry.sha)
    tree.add(b"core.txt", 0o100644, blob.id)
    r.object_store.add_object(tree)
    print("tree  ", tree.id.decode())

    commit = Commit()
    commit.tree = tree.id
    commit.parents = [r.head()]
    commit.author = commit.committer = WHO
    commit.author_time = commit.commit_time = WHEN
    commit.author_timezone = commit.commit_timezone = 0
    commit.encoding = b"UTF-8"
    commit.message = b"a commit written by a library\n"
    r.object_store.add_object(commit)
    print("commit", commit.id.decode())

    r.refs[b"refs/heads/main"] = commit.id
    print("refs/heads/main now points at", r.refs[b"refs/heads/main"].decode()[:12])
PY

cat > tools/try-hook.py <<'PY'
"""Ask Dulwich to commit in a repository whose pre-commit hook refuses."""

import sys

from dulwich import porcelain

try:
    oid = porcelain.commit(
        sys.argv[1],
        message=b"a commit the hook should stop",
        author=b"J Lerner <jl@example.invalid>",
        committer=b"J Lerner <jl@example.invalid>",
    )
    print("dulwich committed", oid.decode()[:12])
except Exception as exc:
    print("dulwich raised", type(exc).__name__ + ":", exc)
PY

cat > tools/fetch-from.py <<'PY'
"""Fetch from a local bare repository, and see what fetching does not do."""

import os
import sys

from dulwich import porcelain
from dulwich.porcelain import NoneStream
from dulwich.repo import Repo

repo_path, remote_path = sys.argv[1], sys.argv[2]

with Repo(repo_path) as r:
    print("origin/main before:", r.refs[b"refs/remotes/origin/main"].decode()[:12])

    try:
        porcelain.fetch(r, "origin", errstream=NoneStream())
    except Exception as exc:
        print("by remote name:    ", type(exc).__name__ + ":", str(exc).splitlines()[0])

    result = porcelain.fetch(r, os.path.abspath(remote_path), errstream=NoneStream())
    for name, sha in sorted(result.refs.items()):
        print("the remote offers  ", name.decode(), sha.decode()[:12])

    wanted = result.refs[b"refs/heads/main"]
    print("object in the store:", wanted in r.object_store)
    print("origin/main after: ", r.refs[b"refs/remotes/origin/main"].decode()[:12])

    r.refs[b"refs/remotes/origin/main"] = wanted
    print("origin/main set to:", r.refs[b"refs/remotes/origin/main"].decode()[:12])
PY

cat > tools/differences.py <<'PY'
"""Three places where Dulwich words the same answer differently."""

import sys

from dulwich import porcelain

repo = sys.argv[1]

print("porcelain.ls_tree:")
porcelain.ls_tree(repo, b"HEAD", outstream=sys.stdout)

print()
print("porcelain.describe: ", porcelain.describe(repo))
print("porcelain.rev_parse:", porcelain.rev_parse(repo, "HEAD"))
print("porcelain.status:   ", porcelain.status(repo))
PY

cat > tools/pre-commit <<'SH'
#!/bin/sh
# A hook that always refuses, so that both Git and the library have to
# decide what to do about it.
echo "the pre-commit hook refuses" >&2
exit 1
SH
chmod +x tools/pre-commit

cat > tools/read-docs.py <<'PY'
"""The documentation that ships with the library."""

import inspect

from dulwich import porcelain
from dulwich.repo import Repo

for name, obj, lines in (
    ("porcelain.fetch", porcelain.fetch, 11),
    ("porcelain.commit", porcelain.commit, 12),
    ("Repo.get_refs", Repo.get_refs, 3),
):
    print("=== " + name)
    print("\n".join((inspect.getdoc(obj) or "").splitlines()[:lines]))
    print()
PY

git init -q --bare -b main origin.git

git init -q -b main work
cd work
git config set user.name "J Lerner"
git config set user.email "jl@example.invalid"
printf 'alpha\nbeta\n' > core.txt
mkdir -p docs
printf '# notes\n' > docs/notes.md
git add -A
GIT_AUTHOR_NAME="J Lerner" GIT_AUTHOR_EMAIL="jl@example.invalid" \
GIT_COMMITTER_NAME="J Lerner" GIT_COMMITTER_EMAIL="jl@example.invalid" \
GIT_AUTHOR_DATE="2026-09-10T09:00:00 +0000" GIT_COMMITTER_DATE="2026-09-10T09:00:00 +0000" \
git commit -q -m "the first import"
git remote add origin ../origin.git
git push -q -u origin main
cd ..

git clone -q origin.git other
cd other
git config set user.name "M Other"
git config set user.email "mo@example.invalid"
printf 'a note from upstream\n' > upstream.txt
git add -A
GIT_AUTHOR_NAME="M Other" GIT_AUTHOR_EMAIL="mo@example.invalid" \
GIT_COMMITTER_NAME="M Other" GIT_COMMITTER_EMAIL="mo@example.invalid" \
GIT_AUTHOR_DATE="2026-09-12T11:00:00 +0000" GIT_COMMITTER_DATE="2026-09-12T11:00:00 +0000" \
git commit -q -m "a commit from upstream"
git push -q origin main
cd ..
rm -rf other
