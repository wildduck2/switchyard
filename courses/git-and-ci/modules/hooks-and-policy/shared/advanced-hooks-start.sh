# One repository, one bare server and the hook scripts for the three contracts that do not look
# like the others: a hook that talks a protocol, a hook that hears about the index, and a hook that
# is asked before housekeeping.
# AHOOKS_DIR is the learner's working folder. It holds server.git, an empty bare repository; book, a
# repository with one commit whose `origin` remote is that bare one; and policy, the scripts the
# lesson installs.
# Nothing here goes near a network: both repositories are directories on the same machine, and the
# Perforce hooks are never run by Perforce, only by `git hook run`.
# The commit has a fixed date, identity and content, so every hash is the same for everybody.
# An existing working folder is left alone, so pressing the setup button twice cannot rebuild a
# repository under a solution.
set -eu
: "${AHOOKS_DIR:=/home/learner/lab/hooks-and-policy/advanced}"
if [ -d "$AHOOKS_DIR" ]; then
  exit 0
fi

mkdir -p "$AHOOKS_DIR/policy"
cd "$AHOOKS_DIR"

cat > policy/proc-receive <<'HOOK'
#!/usr/bin/env python3
# A proc-receive hook. receive-pack hands this one every reference the server was told to keep for
# it, and expects an answer in the same packet format. Nothing is written unless this script writes
# it: taking the reference means taking the whole job.
import subprocess
import sys

inp = sys.stdin.buffer
out = sys.stdout.buffer
log = sys.stderr


def read_packet():
    # Every packet starts with its length in four hexadecimal digits, that length counting the four
    # digits themselves. A length of zero is the flush packet that ends a list.
    head = inp.read(4)
    if len(head) < 4:
        return None
    size = int(head, 16)
    if size == 0:
        return b''
    return inp.read(size - 4)


def write_packet(text):
    data = text.encode()
    out.write(b'%04x' % (len(data) + 4))
    out.write(data)
    out.flush()


def flush():
    out.write(b'0000')
    out.flush()


# First the two sides agree on a version and on what else this hook understands.
while True:
    pkt = read_packet()
    if pkt in (b'', None):
        break
    opening = pkt.decode().strip().replace('\0', ' ')
    log.write('proc-receive: the server opened with %s\n' % opening)
write_packet('version=1\0push-options')
flush()

# Then the references, one packet each.
commands = []
while True:
    pkt = read_packet()
    if pkt in (b'', None):
        break
    commands.append(pkt.decode().rstrip('\n'))
    log.write('proc-receive: asked to take %s\n' % commands[-1])

# Then the push options, if the server said it would send them.
while True:
    pkt = read_packet()
    if pkt in (b'', None):
        break
    log.write('proc-receive: push option %s\n' % pkt.decode().rstrip('\n'))

# Then the answer. ok takes the reference, ng refuses it, and the option lines say what was really
# written, so the pushing side can print a name nobody asked for.
for line in commands:
    old, new, ref = line.split(' ', 2)
    target = 'refs/changes/' + ref[len('refs/for/'):]
    # The old name to report is whatever the queue held before, not the zeros receive-pack sent for
    # a reference it was never going to write.
    was = subprocess.run(['git', 'rev-parse', '--verify', '--quiet', target],
                         capture_output=True, text=True).stdout.strip() or old
    log.write('proc-receive: storing it as %s\n' % target)
    subprocess.run(['git', 'update-ref', target, new], check=True)
    write_packet('ok %s' % ref)
    write_packet('option refname %s' % target)
    write_packet('option old-oid %s' % was)
    write_packet('option new-oid %s' % new)
flush()
HOOK

cat > policy/proc-receive-closed <<'HOOK'
#!/usr/bin/env python3
# The same conversation, ending in a refusal instead.
import sys

inp = sys.stdin.buffer
out = sys.stdout.buffer


def read_packet():
    head = inp.read(4)
    if len(head) < 4:
        return None
    size = int(head, 16)
    if size == 0:
        return b''
    return inp.read(size - 4)


def write_packet(text):
    data = text.encode()
    out.write(b'%04x' % (len(data) + 4))
    out.write(data)
    out.flush()


def flush():
    out.write(b'0000')
    out.flush()


while True:
    if read_packet() in (b'', None):
        break
write_packet('version=1')
flush()

commands = []
while True:
    pkt = read_packet()
    if pkt in (b'', None):
        break
    commands.append(pkt.decode().rstrip('\n'))

for line in commands:
    ref = line.split(' ', 2)[2]
    write_packet('ng %s the review queue is closed until Monday' % ref)
flush()
HOOK

cat > policy/trace-index <<'HOOK'
#!/bin/sh
# $1 is 1 when the working tree was touched, $2 is 1 when a skip-worktree bit changed.
printf 'post-index-change: worktree=%s skip-worktree=%s\n' "$1" "$2"
exit 0
HOOK

cat > policy/trace-auto-gc <<'HOOK'
#!/bin/sh
# Asked before housekeeping runs. It takes no arguments and reads nothing.
echo "pre-auto-gc: housekeeping is about to run" >&2
exit 0
HOOK

cat > policy/busy-auto-gc <<'HOOK'
#!/bin/sh
# The same, refusing. Housekeeping is skipped and the command that asked carries on.
echo "pre-auto-gc: not now, the yard is loading" >&2
exit 1
HOOK

cat > policy/trace-p4-changelist <<'HOOK'
#!/bin/sh
# Perforce would hand this the file holding the changelist description, after the editor.
printf 'p4-changelist: the description is in %s\n' "$1" >&2
printf 'p4-changelist: it reads: '
cat "$1"
exit 0
HOOK

cat > policy/trace-p4-prepare-changelist <<'HOOK'
#!/bin/sh
# The same file, before the editor opens. Refusing here stops the submit.
printf 'p4-prepare-changelist: about to edit %s\n' "$1" >&2
exit 0
HOOK

cat > policy/trace-p4-post-changelist <<'HOOK'
#!/bin/sh
# No arguments, nothing on standard input, and the submit has already happened.
echo "p4-post-changelist: the changelist went in" >&2
exit 0
HOOK

cat > policy/strict-p4-pre-submit <<'HOOK'
#!/bin/sh
# No arguments either. A refusal here stops the submit before it starts.
echo "p4-pre-submit: the oven tests have not been run" >&2
exit 1
HOOK

cat > policy/changelist.txt <<'TXT'
yard: add the jam stall to the list
TXT

chmod 755 policy/proc-receive policy/proc-receive-closed policy/trace-index policy/trace-auto-gc \
  policy/busy-auto-gc policy/trace-p4-changelist policy/trace-p4-prepare-changelist \
  policy/trace-p4-post-changelist policy/strict-p4-pre-submit
chmod 644 policy/changelist.txt

git init -q --bare -b main server.git

git init -q -b main book
cd "$AHOOKS_DIR/book"
git config set --local user.name 'Day Baker'
git config set --local user.email day@yard.example
# Housekeeping is set to run at the slightest excuse, and to run in this terminal rather than in the
# background, so the hook's words land where they can be read. The wider maintenance run is turned
# off so that only the explicit `git gc --auto` in the lesson asks the hook.
git config set --local gc.auto 1
git config set --local gc.autoDetach false
git config set --local maintenance.auto false

printf '%s\n' \
  'The yard opens at five.' \
  'The gate is locked at nine.' \
  > yard.md
git add .
GIT_AUTHOR_DATE='2026-09-20T07:00:00+00:00' GIT_COMMITTER_DATE='2026-09-20T07:00:00+00:00' \
  git commit -q -m 'yard: start the book'

# A side branch that adds a file of its own, so that switching to it really changes the working
# tree without ever touching yard.md and without colliding with anything the lesson stages there.
git switch -q -c side
printf 'The side gate is bolted at nine.\n' > gate.md
git add gate.md
GIT_AUTHOR_DATE='2026-09-20T07:10:00+00:00' GIT_COMMITTER_DATE='2026-09-20T07:10:00+00:00' \
  git commit -q -m 'yard: note the side gate'
git switch -q main

git remote add origin ../server.git
