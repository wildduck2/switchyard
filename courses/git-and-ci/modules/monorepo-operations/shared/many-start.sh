# Several repositories side by side, and one repository with several build roots in it.
# MANY_DIR is the learner's working folder. It holds repos, three small repositories that each have
# an origin in remotes with one commit the clone has not seen yet; control, an empty repository
# whose only job is to hold the list of the other three in its own configuration; and works, a
# single repository with four build roots, a dependency list and a script that turns changed paths
# into the roots that have to be rebuilt.
# works is on a branch called rota that touches one library and one application, so that selecting
# by change has something to select.
# Every commit has a fixed date, identity and content, so every hash is the same for everybody.
# Nothing here goes near a network: every remote is a path on this machine.
# An existing working folder is left alone, so pressing the setup button twice cannot rebuild a
# repository under a solution.
set -eu
: "${MANY_DIR:=/home/learner/lab/monorepo-operations/many}"
if [ -d "$MANY_DIR" ]; then
  exit 0
fi

mkdir -p "$MANY_DIR/repos" "$MANY_DIR/remotes"
cd "$MANY_DIR"

on() {
  GIT_AUTHOR_DATE="$1T07:00:00+00:00" GIT_COMMITTER_DATE="$1T07:00:00+00:00" \
    git commit -q -m "$2"
}

# Three small repositories, each with a bare origin that is one commit ahead.
for name in yard bakery mill; do
  git init -q --bare -b main "remotes/$name.git"
  git init -q -b main "repos/$name"
  cd "$MANY_DIR/repos/$name"
  git config set --local user.name 'Day Baker'
  git config set --local user.email day@yard.example
  printf '%s\n' "The $name." > README.md
  git add README.md
  on 2026-09-01 "$name: the first page"
  printf '%s\n' 'Opens at five.' > hours.md
  git add hours.md
  on 2026-09-02 "$name: the hours"
  git remote add origin "$MANY_DIR/remotes/$name.git"
  git push -q -u origin main
  # One commit that only the origin has, so a fetch does something visible. The local branch and
  # the remote-tracking ref are both put back to where they were, which is the state of a clone
  # that has not fetched since.
  behind=$(git rev-parse HEAD)
  printf '%s\n' "A note left at the $name." > note.md
  git add note.md
  on 2026-09-03 "$name: a note"
  git push -q origin main
  git reset -q --hard "$behind"
  git update-ref refs/remotes/origin/main "$behind"
  cd "$MANY_DIR"
done

# Only the mill has a branch called wip, so that a command which fails in the first two
# repositories has something to succeed at in the third.
git -C "$MANY_DIR/repos/mill" branch -q wip HEAD~1

# The repository that holds the list. It has no content of its own.
git init -q -b main control
cd "$MANY_DIR/control"
git config set --local user.name 'Day Baker'
git config set --local user.email day@yard.example
cd "$MANY_DIR"

# One repository with four build roots.
git init -q -b main works
cd "$MANY_DIR/works"
git config set --local user.name 'Day Baker'
git config set --local user.email day@yard.example
mkdir -p apps/gate apps/oven libs/clock libs/dough policy

for root in apps/gate apps/oven libs/clock libs/dough; do
  printf '%s\n' "The $root unit." > "$root/source.txt"
  cat > "$root/build.sh" <<BUILD
#!/bin/sh
echo "built $root"
BUILD
  chmod 755 "$root/build.sh"
done

cat > deps <<'DEPS'
apps/gate: libs/clock
apps/oven: libs/clock libs/dough
libs/clock:
libs/dough:
DEPS

cat > policy/affected <<'AFFECTED'
#!/bin/sh
# Turn changed paths into the build roots that have to be rebuilt.
# Reads one changed path per line on standard input and prints one root per line, in the order the
# roots appear in deps, with no repeats.
# A root owns a path when the path is inside it. A root is also affected when a root it depends on
# is affected, which is why the second loop runs until a pass adds nothing: a chain of three
# libraries needs three passes to reach the application at the end of it.
set -eu
deps_file=${1:-deps}
all=$(sed -e 's/:.*//' "$deps_file")
hit=""

mark() {
  case " $hit " in
    *" $1 "*) return 1 ;;
  esac
  hit="$hit $1"
  return 0
}

while read -r path; do
  for root in $all; do
    case "$path" in
      "$root"/*) mark "$root" || true ;;
    esac
  done
done

again=1
while [ "$again" = 1 ]; do
  again=0
  for root in $all; do
    case " $hit " in
      *" $root "*) continue ;;
    esac
    for dep in $(sed -n -e "s|^$root: ||p" "$deps_file"); do
      case " $hit " in
        *" $dep "*) mark "$root" && again=1 ;;
      esac
    done
  done
done

for root in $all; do
  case " $hit " in
    *" $root "*) printf '%s\n' "$root" ;;
  esac
done
AFFECTED
chmod 755 policy/affected

git add -A
on 2026-09-01 'works: four roots and a dependency list'

printf '%s\n' 'The yard book, still open.' > README.md
git add README.md
on 2026-09-02 'works: a front page'

git switch -q -c rota
printf '%s\n' 'The clock unit, wound.' > libs/clock/source.txt
printf '%s\n' 'The gate unit, repainted.' > apps/gate/source.txt
git add libs/clock/source.txt apps/gate/source.txt
on 2026-09-03 'works: wind the clock and repaint the gate'

# main carries on without the branch, so that a two-dot diff and a merge-base diff disagree.
git switch -q main
printf '%s\n' 'Flour on order.' > libs/dough/order.txt
git add libs/dough/order.txt
on 2026-09-04 'works: order the flour'
git switch -q rota
