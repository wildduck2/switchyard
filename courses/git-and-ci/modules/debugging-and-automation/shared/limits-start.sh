# A project whose limits file moved into conf/ partway through and later grew a retries
# key, with an uncommitted edit left in that same file so that checking out is impossible.
# LIMITS_DIR is the working folder and yard is the repository.
set -eu
: "${LIMITS_DIR:=/home/learner/lab/debugging-and-automation/limits}"
if [ -d "$LIMITS_DIR" ]; then
  exit 0
fi
mkdir -p "$LIMITS_DIR"
cd "$LIMITS_DIR"

n=0
commit() { # commit <message>
  n=$((n + 1))
  d=$(printf '2026-04-%02dT09:00:00Z' "$n")
  GIT_AUTHOR_NAME="J Lerner" GIT_AUTHOR_EMAIL=jl@example.invalid GIT_AUTHOR_DATE="$d" \
  GIT_COMMITTER_NAME="J Lerner" GIT_COMMITTER_EMAIL=jl@example.invalid GIT_COMMITTER_DATE="$d" \
    git commit -q -m "$1"
}
note() { # note <text>
  printf '%s\n' "$1" >> notes/todo.md
  git add notes/todo.md
}

git init -q -b main yard
cd yard
git config set user.name "J Lerner"
git config set user.email jl@example.invalid
mkdir -p notes

printf 'the atlas service\n' > README.md
git add README.md
commit "a readme"

printf 'workers: 4\ntimeout: 30\n' > limits.yml
git add limits.yml
commit "the limits file"

GIT_COMMITTER_NAME="J Lerner" GIT_COMMITTER_EMAIL=jl@example.invalid \
GIT_COMMITTER_DATE="2026-04-02T09:00:00Z" \
  git tag -a v1 -m "the release before the move"

note "the timeout is too short"
commit "a note"

printf 'workers: 4\ntimeout: 60\n' > limits.yml
git add limits.yml
commit "raise the timeout"

note "the limits belong in their own directory"
commit "another note"

git rm -q limits.yml
commit "drop the old limits file"

mkdir -p conf
printf 'workers: 4\ntimeout: 60\n' > conf/limits.yml
git add conf/limits.yml
commit "add the config directory"

note "the workers are idle"
commit "a third note"

printf 'workers: 8\ntimeout: 60\n' > conf/limits.yml
git add conf/limits.yml
commit "tune the workers"

note "failed calls are never retried"
commit "a fourth note"

printf 'workers: 8\ntimeout: 60\nretries: 3\n' > conf/limits.yml
git add conf/limits.yml
commit "add retries to the limits"

note "the retries need writing up"
commit "a fifth note"

mkdir -p docs
printf 'retries: how many times a failed call is tried again.\n' > docs/limits.md
git add docs/limits.md
commit "document the retries"

note "the readme is out of date"
commit "a sixth note"

printf 'the atlas service\n\nlimits live in conf/limits.yml.\n' > README.md
git add README.md
commit "tidy the readme"

note "a seventh note"
commit "a seventh note"

note "an eighth note"
commit "an eighth note"

note "a ninth note"
commit "a ninth note"

printf 'queue: 100\n' >> conf/limits.yml
