# A repository with a lab credential committed by accident: it is in two paths and in
# one commit message, and deleting the file at the tip did not remove it from history.
# LEAK_DIR is the working folder; yard is the project and srv.git is the server it is
# published to. Nothing has been rewritten yet.
set -eu
: "${LEAK_DIR:=/home/learner/lab/migration-and-history-repair/leak}"
if [ -d "$LEAK_DIR" ]; then
  exit 0
fi
mkdir -p "$LEAK_DIR"
cd "$LEAK_DIR"

commit() { # commit <name> <email> <date> <message>
  GIT_AUTHOR_NAME="$1" GIT_AUTHOR_EMAIL="$2" GIT_AUTHOR_DATE="$3" \
  GIT_COMMITTER_NAME="$1" GIT_COMMITTER_EMAIL="$2" GIT_COMMITTER_DATE="$3" \
    git commit -q -m "$4"
}

git init -q -b main yard
cd yard
git config set user.name "J Lerner"
git config set user.email jl@example.invalid
mkdir -p config docs

printf 'the yard\n' > README.md
git add README.md
commit "J Lerner" jl@example.invalid "2026-06-01T09:00:00Z" "a readme"

printf 'SERVICE_URL=https://service.invalid/api\n' > config/service.env
git add config/service.env
commit "J Lerner" jl@example.invalid "2026-06-02T09:00:00Z" "the service settings"

printf 'SERVICE_URL=https://service.invalid/api\nSERVICE_KEY=LABKEYID0001EXAMPLE\n' > config/service.env
git add config/service.env
commit "P Mehra" pm@example.invalid "2026-06-03T09:00:00Z" "wire up the service"

printf '# setup\n\nexport SERVICE_KEY=LABKEYID0001EXAMPLE\nrun the yard with that in the environment.\n' > docs/setup.md
git add docs/setup.md
commit "P Mehra" pm@example.invalid "2026-06-04T09:00:00Z" "a setup note"

printf 'the yard\n\nsee docs/setup.md to run it.\n' > README.md
git add README.md
commit "J Lerner" jl@example.invalid "2026-06-05T09:00:00Z" "rotate to LABKEYID0001EXAMPLE everywhere"

printf 'SERVICE_URL=https://service.invalid/api\nSERVICE_KEY=${SERVICE_KEY}\n' > config/service.env
git add config/service.env
commit "J Lerner" jl@example.invalid "2026-06-06T09:00:00Z" "read the key from the environment"

printf '# setup\n\nset SERVICE_KEY in the environment before running the yard.\n' > docs/setup.md
git add docs/setup.md
commit "P Mehra" pm@example.invalid "2026-06-07T09:00:00Z" "stop printing the key in the notes"

git gc -q --prune=now 2>/dev/null
cd "$LEAK_DIR"
git init -q --bare srv.git
git -C srv.git symbolic-ref HEAD refs/heads/main
git -C yard push -q "$LEAK_DIR/srv.git" "refs/heads/main:refs/heads/main"
git -C yard remote add origin "$LEAK_DIR/srv.git"
git -C yard fetch -q origin
git -C yard branch -q --set-upstream-to=origin/main main
