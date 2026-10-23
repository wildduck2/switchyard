# An empty bare server, a repository that pushes to it, and the hook scripts for both ends.
# PHOOKS_DIR is the learner's working folder. It holds server.git, a bare repository with no
# commits and no hooks yet; book, a repository with one commit on main and two side branches,
# whose origin is that server; and policy, the scripts the lesson installs, four meant for the
# server's hooks folder and three for the client's.
# Nothing here goes near a network: the remote is a directory on the same machine, which is enough
# to run every receive hook exactly as a real server would.
# The commits have fixed dates, identities and content, so every hash is the same for everybody.
# An existing working folder is left alone, so pressing the setup button twice cannot rebuild a
# repository under a solution.
set -eu
: "${PHOOKS_DIR:=/home/learner/lab/hooks-and-policy/pushing}"
if [ -d "$PHOOKS_DIR" ]; then
  exit 0
fi

mkdir -p "$PHOOKS_DIR/policy"
cd "$PHOOKS_DIR"

cat > policy/trace-pre-push <<'HOOK'
#!/bin/sh
# Runs on the client before anything is sent. $1 is the remote's name, $2 its URL, and every ref
# about to be pushed arrives on standard input as four fields.
echo "pre-push: remote $1 at $2"
while read -r local_ref local_sha remote_ref remote_sha; do
  echo "pre-push:   $local_ref $local_sha -> $remote_ref $remote_sha"
done
exit 0
HOOK

cat > policy/trace-pre-receive <<'HOOK'
#!/bin/sh
# Runs once on the server for the whole push, with no arguments. Every ref arrives on standard
# input as old name, new name and ref. A non-zero exit rejects the entire push.
echo "pre-receive: one run for the whole push" >&2
while read -r old new ref; do
  echo "pre-receive:   $old $new $ref" >&2
done
echo "pre-receive: new objects are held in ${GIT_QUARANTINE_PATH:-no quarantine this time}" >&2
exit 0
HOOK

cat > policy/trace-update <<'HOOK'
#!/bin/sh
# Runs once per ref on the server, with the ref and its old and new names as arguments.
# A non-zero exit rejects that one ref and leaves the rest of the push alone.
echo "update: $1 from $2 to $3" >&2
exit 0
HOOK

cat > policy/trace-post-receive <<'HOOK'
#!/bin/sh
# Runs once for the whole push, after the refs have moved. Same input as pre-receive, but only
# the refs that were actually updated. Its exit status changes nothing.
echo "post-receive: the refs have moved" >&2
while read -r old new ref; do
  echo "post-receive:   $old $new $ref" >&2
done
exit 0
HOOK

cat > policy/trace-post-update <<'HOOK'
#!/bin/sh
# Runs last, once, with the names of the refs that were updated as its arguments.
echo "post-update: updated $*" >&2
exit 0
HOOK

cat > policy/no-wip <<'HOOK'
#!/bin/sh
# An update hook that keeps one branch name off the server and lets everything else through.
case "$1" in
  refs/heads/wip)
    echo "no-wip: half-finished branches stay on your own machine" >&2
    exit 1
    ;;
esac
exit 0
HOOK

cat > policy/closed-for-the-night <<'HOOK'
#!/bin/sh
# A pre-receive hook that rejects the whole push, whatever is in it.
while read -r old new ref; do
  echo "closed-for-the-night: $ref was offered" >&2
done
echo "closed-for-the-night: the yard takes no deliveries after nine" >&2
exit 1
HOOK

cat > policy/show-push-options <<'HOOK'
#!/bin/sh
# A pre-receive hook that reports the options the pusher sent along with the push.
while read -r old new ref; do
  echo "show-push-options: $ref was offered" >&2
done
echo "show-push-options: ${GIT_PUSH_OPTION_COUNT:-0} option(s), the first is ${GIT_PUSH_OPTION_0:-none}" >&2
exit 0
HOOK

cat > policy/stay-home <<'HOOK'
#!/bin/sh
# A pre-push hook that refuses before anything leaves the machine.
echo "stay-home: this copy does not push anywhere" >&2
exit 1
HOOK

chmod 755 policy/trace-pre-push policy/trace-pre-receive policy/trace-update \
  policy/trace-post-receive policy/trace-post-update policy/no-wip \
  policy/closed-for-the-night policy/show-push-options policy/stay-home

git init -q --bare -b main server.git

git init -q -b main book
cd "$PHOOKS_DIR/book"
git config set --local user.name 'Day Baker'
git config set --local user.email day@yard.example

printf '%s\n' \
  'The yard opens at five.' \
  'The gate is locked at nine.' \
  > yard.md
git add .
GIT_AUTHOR_DATE='2026-09-20T07:00:00+00:00' GIT_COMMITTER_DATE='2026-09-20T07:00:00+00:00' \
  git commit -q -m 'yard: start the book'

git switch -q -c side
printf 'Stall 1: bread\nStall 2: jam\n' > stalls.md
git add stalls.md
GIT_AUTHOR_DATE='2026-09-21T07:00:00+00:00' GIT_COMMITTER_DATE='2026-09-21T07:00:00+00:00' \
  git commit -q -m 'yard: list the stalls'

git switch -q -c wip main
printf 'Half an idea about the compost.\n' > scratch.md
git add scratch.md
GIT_AUTHOR_DATE='2026-09-22T07:00:00+00:00' GIT_COMMITTER_DATE='2026-09-22T07:00:00+00:00' \
  git commit -q -m 'yard: half an idea'

git switch -q main
git remote add origin ../server.git
