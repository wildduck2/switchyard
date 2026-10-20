#!/bin/sh
# Builds a repository with every object still loose and a bare depot beside it
# to push into. The depot has a pre-receive hook that reports the quarantine
# directory receive-pack creates for each push.
# FSCK_DIR - where to build it
set -e
D="${FSCK_DIR:?FSCK_DIR is required}"
if [ -d "$D" ]; then exit 0; fi
mkdir -p "$D"; cd "$D"
git init -q -b main yard
cd yard
git config set --local user.name "Day Baker"
git config set --local user.email day@yard.example
c() { GIT_AUTHOR_DATE="$1" GIT_COMMITTER_DATE="$1" git commit -q -m "$2"; }
printf 'The yard ledger\n' > ledger.md
printf 'The mill\n' > mill.md
git add .
c '2026-09-01T07:00:00+00:00' 'yard: open the books'
i=1
while [ "$i" -le 9 ]; do
  if [ $((i % 2)) -eq 0 ]; then f=ledger.md; else f=mill.md; fi
  printf 'entry %02d\n' "$i" >> "$f"
  git add "$f"
  c "2026-09-$(printf '%02d' $((i + 1)))T07:00:00+00:00" "yard: entry $i"
  i=$((i + 1))
done
git branch oven main~2
git branch yard-keep main~5
cd "$D"
git clone -q --bare --no-hardlinks yard depot.git
cat > depot.git/hooks/pre-receive <<'HOOK'
#!/bin/sh
# Runs once per push, before any ref moves, with the pushed objects still in
# the quarantine directory receive-pack made for this push.
echo "quarantine: $(basename "$GIT_QUARANTINE_PATH" | sed 's/-[A-Za-z0-9]*$/-XXXXXX/')"
echo "inside: $(basename "$(dirname "$GIT_QUARANTINE_PATH")")"
echo "files there: $(find "$GIT_QUARANTINE_PATH" -type f | wc -l)"
echo "the store sees: $(git count-objects -v | sed -n 's/^count: //p')"
HOOK
chmod +x depot.git/hooks/pre-receive
