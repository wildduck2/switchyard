# A small repository with a problem: a 200 KB capture file that was committed early,
# deleted at the tip, and is still in every clone. ANALYZE_DIR is the working folder;
# the repository is $ANALYZE_DIR/yard and nothing has been cloned or rewritten yet.
set -eu
: "${ANALYZE_DIR:=/home/learner/lab/migration-and-history-repair/audit}"
if [ -d "$ANALYZE_DIR" ]; then
  exit 0
fi
mkdir -p "$ANALYZE_DIR"
cd "$ANALYZE_DIR"

commit() { # commit <name> <email> <date> <message>
  GIT_AUTHOR_NAME="$1" GIT_AUTHOR_EMAIL="$2" GIT_AUTHOR_DATE="$3" \
  GIT_COMMITTER_NAME="$1" GIT_COMMITTER_EMAIL="$2" GIT_COMMITTER_DATE="$3" \
    git commit -q -m "$4"
}

git init -q -b main yard
cd yard
git config set user.name "J Lerner"
git config set user.email jl@example.invalid
mkdir -p app docs data logs

printf 'the yard\n' > README.md
git add README.md
commit "J Lerner" jl@example.invalid "2026-05-04T09:00:00Z" "a readme"

printf 'def main():\n    print("yard")\n' > app/main.py
git add app/main.py
commit "J Lerner" jl@example.invalid "2026-05-05T09:00:00Z" "the entry point"

printf 'def helper():\n    return 1\n' > app/util.py
git add app/util.py
commit "P Mehra" pm@old.invalid "2026-05-06T09:00:00Z" "a helper"

printf '# guide\n\nhow the yard works.\n' > docs/guide.md
git add docs/guide.md
commit "P Mehra" pm@old.invalid "2026-05-07T09:00:00Z" "a guide"

# 200 KB that does not compress: a chain of sha256 digests, the same every time.
python3 - <<'PY'
import hashlib
h = hashlib.sha256(b"yard").digest()
out = bytearray()
while len(out) < 200000:
    out += h
    h = hashlib.sha256(h).digest()
open("data/big.bin", "wb").write(bytes(out[:200000]))
PY
git add data/big.bin
commit "J Lerner" jl@example.invalid "2026-05-08T09:00:00Z" "a capture of the yard"

printf 'run 1 ok\n' > logs/run.log
git add logs/run.log
commit "J Lerner" jl@example.invalid "2026-05-09T09:00:00Z" "a log"

i=10
while [ "$i" -le 15 ]; do
  printf 'line %s\n' "$i" >> docs/guide.md
  git add docs/guide.md
  commit "P Mehra" pm@old.invalid "2026-05-${i}T09:00:00Z" "guide, note $i"
  i=$((i + 1))
done

GIT_COMMITTER_NAME="J Lerner" GIT_COMMITTER_EMAIL=jl@example.invalid \
GIT_COMMITTER_DATE="2026-05-15T17:00:00Z" \
  git tag -a v1 -m "the first release" HEAD~2

git switch -q -c rota HEAD~3
printf 'monday: J\n' > docs/rota.md
git add docs/rota.md
commit "J Lerner" jl@example.invalid "2026-05-16T09:00:00Z" "a rota"
git switch -q main

printf 'run 2 ok\n' >> logs/run.log
git add logs/run.log
commit "J Lerner" jl@example.invalid "2026-05-17T09:00:00Z" "another run"

git rm -q logs/run.log
commit "J Lerner" jl@example.invalid "2026-05-18T09:00:00Z" "drop the logs"

git rm -q data/big.bin
commit "P Mehra" pm@old.invalid "2026-05-19T09:00:00Z" "drop the capture"

git gc -q --aggressive --prune=now 2>/dev/null
