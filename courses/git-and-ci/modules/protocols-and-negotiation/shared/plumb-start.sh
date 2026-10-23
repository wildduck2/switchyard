# A bare server, a clone one commit ahead of it with two extra branches,
# two wrapper scripts that log how the server process is invoked, and a
# post-receive hook ready to install.
set -eu
: "${PLUMB_DIR:=/home/learner/lab/protocols-and-negotiation/plumbing}"
if [ -d "$PLUMB_DIR" ]; then
  exit 0
fi
mkdir -p "$PLUMB_DIR"
cd "$PLUMB_DIR"
export GIT_AUTHOR_NAME=Yard GIT_AUTHOR_EMAIL=yard@example.invalid
export GIT_COMMITTER_NAME=Yard GIT_COMMITTER_EMAIL=yard@example.invalid
git init -q -b main --bare srv.git
git init -q -b main seed
cd seed
n=1
while [ "$n" -le 3 ]; do
  printf 'entry %s\n' "$n" >> log.md
  git add log.md
  GIT_AUTHOR_DATE="2026-09-01T07:0$n:00+00:00" GIT_COMMITTER_DATE="2026-09-01T07:0$n:00+00:00" \
    git commit -q -m "yard: entry $n"
  n=$((n + 1))
done
GIT_AUTHOR_DATE="2026-09-01T07:04:00+00:00" GIT_COMMITTER_DATE="2026-09-01T07:04:00+00:00" \
  git tag -a v1 -m "yard: release 1"
git switch -q -c topic
printf 'the topic\n' > topic.md
git add topic.md
GIT_AUTHOR_DATE="2026-09-01T07:05:00+00:00" GIT_COMMITTER_DATE="2026-09-01T07:05:00+00:00" \
  git commit -q -m "yard: the topic"
git switch -q main
git push -q ../srv.git main topic v1
cd ..
rm -rf seed
git clone -q srv.git work
cd work
printf 'entry 4\n' >> log.md
git add log.md
GIT_AUTHOR_DATE="2026-09-01T08:00:00+00:00" GIT_COMMITTER_DATE="2026-09-01T08:00:00+00:00" \
  git commit -q -m "yard: entry 4"
git switch -q -c newbr origin/main
printf 'a new branch\n' > new.md
git add new.md
GIT_AUTHOR_DATE="2026-09-01T08:05:00+00:00" GIT_COMMITTER_DATE="2026-09-01T08:05:00+00:00" \
  git commit -q -m "yard: a new branch"
git switch -q -c back origin/main~1
printf 'rewound\n' > rewound.md
git add rewound.md
GIT_AUTHOR_DATE="2026-09-01T08:10:00+00:00" GIT_COMMITTER_DATE="2026-09-01T08:10:00+00:00" \
  git commit -q -m "yard: rewound"
git switch -q main
cd ..
mkdir bin hooks
cat > bin/log-upload-pack <<'SH'
#!/bin/sh
printf 'upload-pack %s\n' "$*" >> "$(dirname "$0")/../calls.log"
exec git upload-pack "$@"
SH
cat > bin/log-receive-pack <<'SH'
#!/bin/sh
printf 'receive-pack %s\n' "$*" >> "$(dirname "$0")/../calls.log"
exec git receive-pack "$@"
SH
cat > hooks/post-receive <<'SH'
#!/bin/sh
while read -r old new ref; do
  printf 'post-receive saw %s\n' "$ref"
done
SH
chmod +x bin/log-upload-pack bin/log-receive-pack hooks/post-receive
