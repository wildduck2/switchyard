# Two histories in one repository. The yardstick project was imported on its own branch
# with its own root commit, and the current project was started fresh, so nothing connects
# them. One commit in the current history also went in with the message "wip". GRAFT_DIR is
# the working folder; yard is the repository and srv.git is a server it is published to.
set -eu
: "${GRAFT_DIR:=/home/learner/lab/migration-and-history-repair/graft}"
if [ -d "$GRAFT_DIR" ]; then
  exit 0
fi
mkdir -p "$GRAFT_DIR"
cd "$GRAFT_DIR"

commit() { # commit <name> <email> <date> <message>
  GIT_AUTHOR_NAME="$1" GIT_AUTHOR_EMAIL="$2" GIT_AUTHOR_DATE="$3" \
  GIT_COMMITTER_NAME="$1" GIT_COMMITTER_EMAIL="$2" GIT_COMMITTER_DATE="$3" \
    git commit -q -m "$4"
}

git init -q -b legacy yard
cd yard
git config set user.name "J Lerner"
git config set user.email jl@example.invalid
mkdir -p tools

printf 'the yardstick\n' > README.md
git add README.md
commit "J Lerner" jl@example.invalid "2025-06-02T09:00:00Z" "the first yardstick"

printf 'echo "$1 metres"\n' > tools/measure.sh
git add tools/measure.sh
commit "P Mehra" pm@example.invalid "2025-06-03T09:00:00Z" "measure in metres"

printf 'echo "report for $1"\n' > tools/report.sh
git add tools/report.sh
commit "J Lerner" jl@example.invalid "2025-06-04T09:00:00Z" "a report tool"

git checkout -q --orphan main
git rm -q -rf .
mkdir -p tools

printf 'the yardstick\n\nrewritten from scratch.\n' > README.md
printf 'echo "$1 metres"\n' > tools/measure.sh
git add README.md tools/measure.sh
commit "J Lerner" jl@example.invalid "2026-01-05T09:00:00Z" "a fresh start"

printf 'echo "report for $1"\n' > tools/report.sh
git add tools/report.sh
commit "P Mehra" pm@example.invalid "2026-01-06T09:00:00Z" "wip"

printf 'echo "$1 metres, rounded"\n' > tools/measure.sh
git add tools/measure.sh
commit "P Mehra" pm@example.invalid "2026-01-07T09:00:00Z" "round to the nearest metre"

printf 'the yardstick\n\nrewritten from scratch.\n\nmeasure.sh and report.sh live in tools.\n' > README.md
git add README.md
commit "J Lerner" jl@example.invalid "2026-01-08T09:00:00Z" "document the tools"

git gc -q --prune=now 2>/dev/null
cd "$GRAFT_DIR"
git init -q --bare srv.git
git -C srv.git symbolic-ref HEAD refs/heads/main
git -C yard push -q "$GRAFT_DIR/srv.git" "refs/heads/main:refs/heads/main" "refs/heads/legacy:refs/heads/legacy"
git -C yard remote add origin "$GRAFT_DIR/srv.git"
git -C yard fetch -q origin
git -C yard branch -q --set-upstream-to=origin/main main
