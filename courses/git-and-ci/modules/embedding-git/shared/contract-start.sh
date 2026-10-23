set -eu
: "${CONTRACT_DIR:=/home/learner/lab/embedding-git/contract-lab}"
if [ -d "$CONTRACT_DIR" ]; then exit 0; fi
mkdir -p "$CONTRACT_DIR"
cd "$CONTRACT_DIR"

export GIT_AUTHOR_NAME="J Lerner"
export GIT_AUTHOR_EMAIL="jl@example.invalid"
export GIT_COMMITTER_NAME="J Lerner"
export GIT_COMMITTER_EMAIL="jl@example.invalid"
export GIT_AUTHOR_DATE="2026-09-10T09:00:00 +0000"
export GIT_COMMITTER_DATE="2026-09-10T09:00:00 +0000"

build() {
    git init -q -b main "$1"
    git -C "$1" config set user.name "J Lerner"
    git -C "$1" config set user.email "jl@example.invalid"
    mkdir -p "$1/docs"
    printf 'alpha\nbeta\n' > "$1/core.txt"
    printf 'the readme of %s\n' "$2" > "$1/docs/readme.md"
    head -c 200000 /dev/zero | tr '\0' 'x' > "$1/large.txt"
    git -C "$1" add -A
    git -C "$1" commit -q -m "the first import"
    git -C "$1" tag v1
}

mkdir -p repos
build repos/alpha alpha
build repos/beta beta
build unlisted unlisted
printf 'this content was never meant to be served\n' > unlisted/core.txt
git -C unlisted commit -q -am "a change nobody outside should see"

mkdir -p tools

cat > tools/naive.py <<'PY'
"""An inspection endpoint written the way they usually start out."""

import os
import subprocess
import sys

BASE = os.path.join(os.path.dirname(os.path.dirname(os.path.abspath(__file__))), "repos")


def run(repository, *args):
    where = os.path.join(BASE, repository)
    done = subprocess.run(
        ["/usr/bin/git", "-C", where, *args],
        stdout=subprocess.PIPE,
        stderr=subprocess.PIPE,
    )
    return done.stdout.decode().strip() or done.stderr.decode().strip()


repository, revision, path = sys.argv[1], sys.argv[2], sys.argv[3]
print(run(repository, "rev-parse", "--verify", revision))
print(run(repository, "cat-file", "-p", "%s:%s" % (revision, path)))
PY

cat > tools/endpoint.py <<'PY'
"""The same endpoint, with a contract."""

import os
import re
import subprocess
import sys

HERE = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
ALLOWED = {
    "alpha": os.path.join(HERE, "repos", "alpha"),
    "beta": os.path.join(HERE, "repos", "beta"),
}
REVISION = re.compile(r"\A[0-9A-Za-z][0-9A-Za-z._/^~{}-]{0,199}\Z")
LIMIT = 65536
GIT = "/usr/bin/git"


def environment():
    env = dict(os.environ)
    env["GIT_TERMINAL_PROMPT"] = "0"
    env["GIT_OPTIONAL_LOCKS"] = "0"
    env["GIT_PAGER"] = "cat"
    env["LC_ALL"] = "C"
    return env


def git(where, *args, timeout=10):
    done = subprocess.run(
        [GIT, "-C", where, "--no-pager", *args],
        stdout=subprocess.PIPE,
        stderr=subprocess.DEVNULL,
        env=environment(),
        timeout=timeout,
    )
    return done.returncode, done.stdout


def inspect(repository, revision, path):
    where = ALLOWED.get(repository)
    if where is None:
        return "no-such-repository"
    if not REVISION.match(revision):
        return "bad-revision"
    if path.startswith("/") or ".." in path.split("/") or path == "":
        return "bad-path"

    status, out = git(where, "rev-parse", "--verify", "--quiet", "--end-of-options",
                      revision + "^{commit}")
    if status != 0:
        return "no-such-revision"
    commit = out.decode().strip()

    status, out = git(where, "rev-parse", "--verify", "--quiet", "--end-of-options",
                      "%s:%s" % (commit, path))
    if status != 0:
        return "no-such-path"
    blob = out.decode().strip()

    status, out = git(where, "cat-file", "-s", blob)
    if status != 0:
        return "no-such-object"
    size = int(out)
    if size > LIMIT:
        return "too-large commit=%s blob=%s bytes=%d" % (commit[:12], blob[:12], size)

    return "ok commit=%s blob=%s bytes=%d" % (commit[:12], blob[:12], size)


print(inspect(sys.argv[1], sys.argv[2], sys.argv[3]))
PY

cat > tools/naming.py <<'PY'
"""Two ways to turn a name from a stranger into a directory."""

import os

HERE = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
BASE = os.path.join(HERE, "repos")
ALLOWED = {
    "alpha": os.path.join(BASE, "alpha"),
    "beta": os.path.join(BASE, "beta"),
}

for name in ["alpha", "gamma", "../unlisted"]:
    joined = os.path.normpath(os.path.join(BASE, name))
    print("%-13s join gives %-14s under repos: %-5s  in the allow-list: %s" % (
        name,
        joined[len(HERE) + 1:],
        joined.startswith(BASE + os.sep),
        name in ALLOWED,
    ))
PY

cat > tools/cases.txt <<'CASES'
alpha HEAD docs/readme.md
beta v1 core.txt
alpha HEAD large.txt
alpha HEAD docs/missing.md
alpha nosuchbranch core.txt
alpha --show-toplevel core.txt
alpha HEAD ../unlisted/core.txt
alpha HEAD /etc/hostname
../unlisted HEAD core.txt
gamma HEAD core.txt
CASES

cat > tools/run-cases.sh <<'RUNNER'
# Feed every case to the endpoint named in $1.
while read -r repository revision path; do
    printf '%-14s %-16s %-22s -> ' "$repository" "$revision" "$path"
    python3 "$1" "$repository" "$revision" "$path" 2>&1 | head -1
done < "$(dirname "$1")/cases.txt"
RUNNER

chmod a+r tools/naming.py tools/naive.py tools/endpoint.py tools/cases.txt tools/run-cases.sh
