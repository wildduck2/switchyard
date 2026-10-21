set -eu
: "${EMBED_DIR:=/home/learner/lab/embedding-git/subprocess}"
if [ -d "$EMBED_DIR" ]; then exit 0; fi

mkdir -p "$EMBED_DIR/tools"
cd "$EMBED_DIR"

cat > tools/gitcall.py <<'PY'
"""Calling Git from an application, with the rules made explicit.

No shell. Bytes, not text. An explicit repository. An explicit
environment. An exit status that is read rather than assumed.
"""

import os
import subprocess

GIT = "/usr/bin/git"


def environment():
    """The environment a Git subprocess should get, and no more."""
    env = dict(os.environ)
    env["GIT_TERMINAL_PROMPT"] = "0"   # never stop to ask a human for a password
    env["GIT_OPTIONAL_LOCKS"] = "0"    # do not write the index just to read it
    env["GIT_PAGER"] = "cat"           # there is no terminal to page to
    env["LC_ALL"] = "C"                # messages in one language, whatever the host
    return env


def git(repo, *args, stdin=None, timeout=30):
    """Run one Git command. Returns (status, stdout, stderr), all bytes."""
    done = subprocess.run(
        [GIT, "-C", repo, "--no-pager", *args],
        input=stdin,
        stdout=subprocess.PIPE,
        stderr=subprocess.PIPE,
        env=environment(),
        timeout=timeout,
    )
    return done.returncode, done.stdout, done.stderr


def records(data):
    """Split the output of a -z command into its records."""
    parts = data.split(b"\0")
    if parts and parts[-1] == b"":
        parts.pop()
    return parts
PY

cat > tools/noshell.py <<'PY'
"""The same question asked twice: through a shell, and without one."""

import subprocess
import sys

from gitcall import GIT, environment, git

repo = sys.argv[1]
name = "a $HOME file.txt"

print("the path we are asking about:", name)

line = GIT + " -C " + repo + " log --oneline -- " + name
print()
print("through a shell:", line)
done = subprocess.run(line, shell=True, stdout=subprocess.PIPE,
                      stderr=subprocess.PIPE, env=environment())
print("  status", done.returncode)
print("  stdout", done.stdout)
print("  stderr", done.stderr.decode().splitlines()[0])

print()
print("as a list of arguments, no shell:")
status, out, err = git(repo, "log", "--oneline", "--", name)
print("  status", status)
print("  stdout", out)
PY

cat > tools/show-status.py <<'PY'
"""Read git status --porcelain=v2 -z the way a program should."""

import sys

from gitcall import git, records

status, out, err = git(sys.argv[1], "status", "--porcelain=v2", "-z")
if status != 0:
    sys.exit("git status failed (%d): %s" % (status, err.decode()))

fields = records(out)
i = 0
while i < len(fields):
    rec = fields[i]
    kind = rec[:1]
    if kind == b"2":
        # A rename or a copy. Its original path is the record that follows.
        path = rec.split(b" ", 9)[-1]
        i += 1
        origin = fields[i]
        print("renamed  ", path.decode(), "<-", origin.decode())
    elif kind == b"1":
        print("changed  ", rec.split(b" ", 8)[-1].decode(), "   code", rec[2:4].decode())
    elif kind == b"?":
        print("untracked", rec[2:].decode())
    elif kind == b"u":
        print("unmerged ", rec.split(b" ", 10)[-1].decode())
    i += 1
PY

cat > tools/objects.py <<'PY'
"""One long-lived git cat-file --batch, asked several questions."""

import subprocess
import sys

from gitcall import GIT, environment

repo, wanted = sys.argv[1], sys.argv[2:]

proc = subprocess.Popen(
    [GIT, "-C", repo, "cat-file", "--batch"],
    stdin=subprocess.PIPE,
    stdout=subprocess.PIPE,
    env=environment(),
)
try:
    for name in wanted:
        proc.stdin.write(name.encode() + b"\n")
        proc.stdin.flush()
        header = proc.stdout.readline()
        if header.endswith(b" missing\n"):
            print(header.decode().rstrip())
            continue
        oid, kind, size = header.split()
        body = proc.stdout.read(int(size))
        proc.stdout.read(1)          # the newline Git writes after every body
        print(oid.decode()[:12], kind.decode(), size.decode(), repr(body[:32]))
finally:
    proc.stdin.close()
    print("batch exited with", proc.wait())
PY

cat > tools/guard.py <<'PY'
"""Exit statuses, errors, and a subprocess that has to be cancelled."""

import subprocess
import sys

from gitcall import GIT, environment, git

repo = sys.argv[1]

status, out, err = git(repo, "cat-file", "-e", "HEAD^{commit}")
print("HEAD names a commit:", status == 0, "  status", status)

status, out, err = git(repo, "cat-file", "-e", "de" * 20)
print("that id names an object:", status == 0, "  status", status)

status, out, err = git(repo, "rev-parse", "--verify", "--quiet", "nosuchref")
print("rev-parse nosuchref: status", status, " stdout", out, " stderr", err)

status, out, err = git("/nonexistent", "status")
print("a repository that is not there: status", status)
print("   ", err.decode().strip())

proc = subprocess.Popen(
    [GIT, "-C", repo, "cat-file", "--batch"],
    stdin=subprocess.PIPE,
    stdout=subprocess.PIPE,
    env=environment(),
)
try:
    proc.wait(timeout=1)
    print("the batch process exited by itself:", proc.returncode)
except subprocess.TimeoutExpired:
    proc.terminate()
    print("still waiting for a request after a second; terminated:", proc.wait())
PY

cat > tools/names.py <<'PY'
"""File names are bytes. Three ways of getting them out of Git."""

import os
import sys

from gitcall import git, records

repo = sys.argv[1]

status, out, err = git(repo, "ls-files")
print("ls-files, one name per line, quoted wherever Git thinks it must:")
for line in out.splitlines():
    print("   ", line)

status, out, err = git(repo, "ls-files", "-z")
print()
print("ls-files -z, nothing quoted, and os.fsdecode for each name:")
for rec in records(out):
    print("   ", repr(rec), "->", os.fsdecode(rec))

status, out, err = git(repo, "-c", "core.quotePath=false", "ls-files")
print()
print("with core.quotePath=false, the accented name is not quoted either:")
for line in out.splitlines():
    print("   ", line)
PY

git init -q -b main work
cd work
git config set user.name "J Lerner"
git config set user.email "jl@example.invalid"

c() {
  GIT_AUTHOR_NAME="J Lerner" GIT_AUTHOR_EMAIL="jl@example.invalid" \
  GIT_COMMITTER_NAME="J Lerner" GIT_COMMITTER_EMAIL="jl@example.invalid" \
  GIT_AUTHOR_DATE="$1" GIT_COMMITTER_DATE="$1" \
  git commit -q -m "$2"
}

printf 'alpha\nbeta\ngamma\n' > core.txt
mkdir -p docs
printf '# notes\n\nthe first note\n' > docs/notes.md
git add -A
c "2026-09-10T09:00:00 +0000" "the first import"

printf 'x\n' > 'a $HOME file.txt'
printf 'a name with an accent in it\n' > "$(printf 'caf\303\251.txt')"
git add -A
c "2026-09-11T10:00:00 +0000" "two awkward names"
