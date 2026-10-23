set -eu
: "${COMPAT_DIR:=/home/learner/lab/embedding-git/compatibility}"
if [ -d "$COMPAT_DIR" ]; then exit 0; fi
mkdir -p "$COMPAT_DIR"
cd "$COMPAT_DIR"

export GIT_AUTHOR_NAME="J Lerner"
export GIT_AUTHOR_EMAIL="jl@example.invalid"
export GIT_COMMITTER_NAME="J Lerner"
export GIT_COMMITTER_EMAIL="jl@example.invalid"
export GIT_AUTHOR_DATE="2026-09-10T09:00:00 +0000"
export GIT_COMMITTER_DATE="2026-09-10T09:00:00 +0000"

start() {
    git init -q -b main "$1"
    git -C "$1" config set user.name "J Lerner"
    git -C "$1" config set user.email "jl@example.invalid"
}

# A repository whose policy hook lives where core.hooksPath says, not in .git/hooks.
start hooks
mkdir -p hooks/policy
cat > hooks/policy/pre-commit <<'HOOK'
#!/bin/sh
echo "policy: every commit must be reviewed first" >&2
exit 1
HOOK
chmod +x hooks/policy/pre-commit
git -C hooks config set core.hooksPath policy
printf 'alpha\n' > hooks/a.txt
git -C hooks add a.txt
git -C hooks -c core.hooksPath=/dev/null commit -q -m "the first import"

# A repository that asks for normalised line endings.
start eol
printf '* text=auto\n' > eol/.gitattributes
printf 'alpha\r\nbeta\r\n' > eol/windows.txt
git -C eol add .gitattributes windows.txt 2> /dev/null
git -C eol commit -q -m "the first import"

# A repository with a clean filter on its text files.
start filters
printf '*.txt filter=upper\n' > filters/.gitattributes
git -C filters config set filter.upper.clean "tr a-z A-Z"
git -C filters config set filter.upper.smudge cat
printf 'alpha beta\n' > filters/shouted.txt
git -C filters add .gitattributes shouted.txt
git -C filters commit -q -m "the first import"

# A repository that ignores one path.
start ignored
printf 'local.env\n' > ignored/.gitignore
printf 'alpha\n' > ignored/a.txt
printf 'VALUE=labpass\n' > ignored/local.env
git -C ignored add .gitignore a.txt
git -C ignored commit -q -m "the first import"

# A repository whose tip carries a signature header that is not a signature.
start signed
printf 'alpha\n' > signed/a.txt
git -C signed add a.txt
git -C signed commit -q -m "the first import"
TREE=$(git -C signed rev-parse 'HEAD^{tree}')
PARENT=$(git -C signed rev-parse HEAD)
{
    echo "tree $TREE"
    echo "parent $PARENT"
    echo "author J Lerner <jl@example.invalid> 1789117200 +0000"
    echo "committer J Lerner <jl@example.invalid> 1789117200 +0000"
    echo "gpgsig -----BEGIN PGP SIGNATURE-----"
    echo " "
    echo " this is not a real signature"
    echo " -----END PGP SIGNATURE-----"
    echo ""
    echo "a commit that only looks signed"
} > signed/object.txt
NEW=$(git -C signed hash-object -t commit -w --stdin < signed/object.txt)
git -C signed update-ref refs/heads/main "$NEW"

# A private GnuPG home, created now so that no first-run notices appear later.
mkdir -p gnupghome
chmod 700 gnupghome
GNUPGHOME="$COMPAT_DIR/gnupghome" gpg --list-keys > /dev/null 2>&1 || true

# A credential helper: an ordinary program that speaks a line protocol.
mkdir -p bin
cat > bin/git-credential-lab <<'HELPER'
#!/bin/sh
case "$1" in
    get)
        while read -r line; do
            [ -z "$line" ] && break
            echo "the helper was asked about: $line" >&2
        done
        echo "username=learner"
        echo "password=labpass"
        ;;
    store)
        echo "the helper was asked to store a credential" >&2
        ;;
    erase)
        echo "the helper was asked to erase a credential" >&2
        ;;
esac
HELPER
chmod +x bin/git-credential-lab

start client
git -C client config set credential.helper lab
printf 'alpha\n' > client/a.txt
git -C client add a.txt
git -C client commit -q -m "the first import"

mkdir -p tools

cat > tools/commit-with-library.py <<'PY'
"""Commit whatever is staged, using the library rather than git."""

import sys

from dulwich import porcelain
from dulwich.repo import Repo

WHO = b"J Lerner <jl@example.invalid>"
WHEN = 1789117200

with Repo(sys.argv[1]) as repo:
    new = porcelain.commit(
        repo,
        message=sys.argv[2].encode(),
        author=WHO,
        committer=WHO,
        author_timestamp=WHEN,
        author_timezone=0,
        commit_timestamp=WHEN,
        commit_timezone=0,
    )
    print("the library committed %s" % new.decode()[:12])
PY

cat > tools/open-each.py <<'PY'
"""Open every repository named on the command line."""

import sys

from dulwich.repo import Repo

for path in sys.argv[1:]:
    with Repo(path) as repo:
        print("%-10s opened, head %s" % (path, repo.head().decode()[:12]))
PY

cat > tools/add-with-library.py <<'PY'
"""Stage paths with the library, then report what the index holds."""

import sys

from dulwich import porcelain
from dulwich.repo import Repo

with Repo(sys.argv[1]) as repo:
    porcelain.add(repo, paths=sys.argv[2:])
    print("add returned without raising")
    print("the index holds: %s" % " ".join(sorted(p.decode() for p in repo.open_index())))
PY

cat > tools/read-signature.py <<'PY'
"""Report what the library can say about a signature header."""

import sys

from dulwich.repo import Repo

with Repo(sys.argv[1]) as repo:
    commit = repo[repo.head()]
    print("subject:         %s" % commit.message.decode().strip())
    print("gpgsig present:  %s" % (commit.gpgsig is not None))
    print("gpgsig first line: %s" % commit.gpgsig.splitlines()[0].decode())
    print("verified:        the library has no answer to give")
PY

chmod a+r tools/open-each.py tools/commit-with-library.py tools/add-with-library.py tools/read-signature.py
