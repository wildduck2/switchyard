#!/bin/sh
# Builds a repository whose history sits in one pack with three loose objects on
# top of it, beside an exact file copy taken while nothing was running. The copy
# is the backup every repair in this lesson draws from.
# REPAIR_DIR - where to build it
set -e
D="${REPAIR_DIR:?REPAIR_DIR is required}"
if [ -d "$D" ]; then exit 0; fi
mkdir -p "$D"; cd "$D"
git init -q -b main yard
cd yard
git config set --local user.name "Day Baker"
git config set --local user.email day@yard.example
c() { GIT_AUTHOR_DATE="$1" GIT_COMMITTER_DATE="$1" git commit -q -m "$2"; }
mkdir -p notes
printf 'The yard ledger\n' > ledger.md
printf 'The mill\n' > mill.md
printf 'Notes on the oven\n' > notes/book.md
git add .
c '2026-09-01T07:00:00+00:00' 'yard: open the books'
i=1
while [ "$i" -le 11 ]; do
  case $((i % 3)) in
    0) f=ledger.md ;;
    1) f=mill.md ;;
    *) f=notes/book.md ;;
  esac
  printf 'entry %02d\n' "$i" >> "$f"
  git add "$f"
  c "2026-09-$(printf '%02d' $((i + 1)))T07:00:00+00:00" "yard: entry $i"
  i=$((i + 1))
done
git repack -adq
printf 'a late entry\n' >> ledger.md
git add ledger.md
c '2026-09-13T07:00:00+00:00' 'yard: a late entry'
cd "$D"
cp -r yard backup
