# A repository whose two branches conflict, in one of the shapes this lesson resolves. KINDS_DIR chooses
# where it goes and KINDS_SHAPE which conflict is waiting:
#   styles   main and night-rota added a different Wednesday line and the same Saturday line, so the
#            merge conflicts in rota.md with a shared line inside the conflicted region
#   renamed  main deleted rack.md and move-rack renamed it to rack-oven.md and added a line, so the
#            merge is a rename/delete
#   added    main and open-sign each added a sign.md of their own, so the merge is an add/add
#   filedir  main added a file called stock and dir-stock added a directory of the same name
# No merge has been started: the repository is left on main with a clean tree. An existing repository is
# left alone, so pressing the setup button twice cannot rebuild it under a solution. The dates and the
# identity are fixed, so every commit has the same hash for everybody; the identity is --local, so a
# learner who has configured none still gets commits and their --global settings are untouched.
set -eu
: "${KINDS_DIR:=/home/learner/lab/merge-engine/kinds}"
: "${KINDS_SHAPE:=styles}"
if git -C "$KINDS_DIR" rev-parse --is-inside-work-tree >/dev/null 2>&1; then
  exit 0
fi
mkdir -p "$KINDS_DIR"
cd "$KINDS_DIR"
git init -b main -q
git config set --local user.name 'Hillside Bakery'
git config set --local user.email bakery@example.com
d1='2026-09-20T07:00:00+00:00'
d2='2026-09-21T07:00:00+00:00'
d3='2026-09-22T07:00:00+00:00'

case "$KINDS_SHAPE" in
  styles)
    printf 'Monday: Day Baker\nTuesday: Day Baker\n' > rota.md
    git add rota.md
    GIT_AUTHOR_DATE="$d1" GIT_COMMITTER_DATE="$d1" git commit -q -m 'Post the rota'
    git switch -q -c night-rota
    printf 'Wednesday: Night Baker\nSaturday: closed\n' >> rota.md
    GIT_AUTHOR_DATE="$d2" GIT_COMMITTER_DATE="$d2" git commit -q -a -m 'Put the night shift on Wednesday'
    git switch -q main
    printf 'Wednesday: Day Baker\nSaturday: closed\n' >> rota.md
    GIT_AUTHOR_DATE="$d3" GIT_COMMITTER_DATE="$d3" git commit -q -a -m 'Put the day shift on Wednesday'
    ;;
  renamed)
    printf 'The yard opens at five.\n' > yard.md
    printf 'Rack oven\nPreheat to 230\n' > rack.md
    git add yard.md rack.md
    GIT_AUTHOR_DATE="$d1" GIT_COMMITTER_DATE="$d1" git commit -q -m 'Start the yard book'
    git switch -q -c move-rack
    git mv rack.md rack-oven.md
    printf 'Night crew: half load\n' >> rack-oven.md
    GIT_AUTHOR_DATE="$d2" GIT_COMMITTER_DATE="$d2" git commit -q -a -m 'Rename and extend the rack sheet'
    git switch -q main
    git rm -q rack.md
    GIT_AUTHOR_DATE="$d3" GIT_COMMITTER_DATE="$d3" git commit -q -m 'Scrap the rack sheet'
    ;;
  added)
    printf 'The yard opens at five.\n' > yard.md
    git add yard.md
    GIT_AUTHOR_DATE="$d1" GIT_COMMITTER_DATE="$d1" git commit -q -m 'Start the yard book'
    git switch -q -c open-sign
    printf 'Open every day.\n' > sign.md
    git add sign.md
    GIT_AUTHOR_DATE="$d2" GIT_COMMITTER_DATE="$d2" git commit -q -m 'Put up the open sign'
    git switch -q main
    printf 'Closed on Mondays.\n' > sign.md
    git add sign.md
    GIT_AUTHOR_DATE="$d3" GIT_COMMITTER_DATE="$d3" git commit -q -m 'Put up the Monday sign'
    ;;
  filedir)
    printf 'The yard opens at five.\n' > yard.md
    git add yard.md
    GIT_AUTHOR_DATE="$d1" GIT_COMMITTER_DATE="$d1" git commit -q -m 'Start the yard book'
    git switch -q -c dir-stock
    mkdir stock
    printf 'Flour: 20 sacks\n' > stock/flour.md
    printf 'Yeast: 4 tins\n' > stock/yeast.md
    git add stock
    GIT_AUTHOR_DATE="$d2" GIT_COMMITTER_DATE="$d2" git commit -q -m 'Count the stock in a directory'
    git switch -q main
    printf 'Stock is counted on Fridays.\n' > stock
    git add stock
    GIT_AUTHOR_DATE="$d3" GIT_COMMITTER_DATE="$d3" git commit -q -m 'Note when stock is counted'
    ;;
esac
