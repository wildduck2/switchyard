# A repository with enough files that `git status` has to do real work, and a hook for pretending a
# filesystem monitor is running.
# STAT_DIR is the learner's working folder. It holds big, a repository of three thousand and two
# tracked files over forty directories with one commit, an ignored build directory, and policy, the
# fsmonitor hook the lesson installs.
# The files are two lines each: the point is how many of them there are, not what is in them.
# Nothing here goes near a network, and nothing outside the working folder is touched.
# The commit has a fixed date, identity and content, so every hash is the same for everybody.
# An existing working folder is left alone, so pressing the setup button twice cannot rebuild a
# repository under a solution.
set -eu
: "${STAT_DIR:=/home/learner/lab/monorepo-operations/status}"
if [ -d "$STAT_DIR" ]; then
  exit 0
fi

mkdir -p "$STAT_DIR/policy"
cd "$STAT_DIR"

cat > policy/fsmonitor-all <<'HOOK'
#!/bin/sh
# A filesystem monitor that knows nothing, in the shape Git expects.
# Git runs this hook as: <hook> 2 <token>, where 2 is the protocol version and the token is what
# this hook returned last time.
# The answer is a token of our own on the first line, then the paths that have changed since that
# token, separated by NUL bytes. A single slash means: assume everything has changed.
# A real monitor — watchman, or Git's own daemon on a platform that has one — answers with the
# handful of paths that really did change, which is what makes the index refresh cheap.
printf 'yard-token\n'
printf '/\0'
HOOK
chmod 755 policy/fsmonitor-all

git init -q -b main big
cd "$STAT_DIR/big"
git config set --local user.name 'Day Baker'
git config set --local user.email day@yard.example

printf '%s\n' 'The yard book, in rather more files than usual.' > README.md
printf '%s\n' 'build/' > .gitignore

d=1
while [ $d -le 40 ]; do
  dir="dir$(printf '%02d' $d)"
  mkdir "$dir"
  f=1
  while [ $f -le 75 ]; do
    printf '%s\n' 'The yard opens at five.' 'The gate is locked at nine.' \
      > "$dir/file$(printf '%03d' $f).txt"
    f=$((f + 1))
  done
  d=$((d + 1))
done

git add -A
GIT_AUTHOR_DATE='2026-09-01T07:00:00+00:00' GIT_COMMITTER_DATE='2026-09-01T07:00:00+00:00' \
  git commit -q -m 'book: three thousand files and a gate'

mkdir build
printf '%s\n' 'output nobody tracks' > build/out.txt
printf '%s\n' 'more of the same' > build/log.txt
