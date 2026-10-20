#!/bin/sh
# Builds a repository with enough history for a commit-graph to be worth writing:
# forty commits on main touching three files in turn, plus a side branch of six
# commits merged back in, all with fixed dates.
# GRAPH_DIR - where to build it
set -e
D="${GRAPH_DIR:?GRAPH_DIR is required}"
if [ -d "$D" ]; then exit 0; fi
mkdir -p "$D"; cd "$D"
git init -q -b main yard
cd yard
git config set --local user.name "Day Baker"
git config set --local user.email day@yard.example
mkdir -p notes
c() { GIT_AUTHOR_DATE="$1" GIT_COMMITTER_DATE="$1" git commit -q -m "$2"; }
d() { printf '2026-%02d-%02dT07:00:00+00:00' "$1" "$2"; }
printf 'The yard ledger\n' > ledger.md
printf 'The mill\n' > mill.md
printf 'Notes\n' > notes/book.md
git add .
c "$(d 1 1)" 'yard: open the books'
i=1
while [ "$i" -le 39 ]; do
  m=$(( (i / 28) + 1 ))
  day=$(( (i % 28) + 1 ))
  case $(( i % 3 )) in
    0) f=ledger.md ;;
    1) f=mill.md ;;
    *) f=notes/book.md ;;
  esac
  printf 'entry %02d\n' "$i" >> "$f"
  git add "$f"
  c "$(d "$m" "$day")" "yard: entry $i"
  i=$((i + 1))
done
git switch -q -c oven main~10
j=1
while [ "$j" -le 6 ]; do
  printf 'oven note %d\n' "$j" >> oven.md
  git add oven.md
  c "$(d 5 "$j")" "oven: note $j"
  j=$((j + 1))
done
git switch -q main
GIT_AUTHOR_DATE="$(d 6 1)" GIT_COMMITTER_DATE="$(d 6 1)" \
  git merge -q --no-ff -m 'yard: bring in the oven notes' oven
git branch -q -D oven
git repack -adq
