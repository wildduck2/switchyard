# A topic branch and a mail sink on the loopback address, for practising git send-email.
# SINK_DIR is the learner's working folder. It holds book, a repository whose branch series has
# three commits main does not, and sink.py, a very small SMTP server that accepts anything and
# writes every message it is given into a directory, one file per message, with a line in
# envelope.log for each. Nothing leaves the machine: the sink listens on 127.0.0.1 only.
# The commits have fixed dates, identities and content, so every hash is the same for everybody.
# An existing working folder is left alone, so pressing the setup button twice cannot rebuild a
# repository under a solution.
set -eu
: "${SINK_DIR:=/home/learner/lab/email-and-patches/sending}"
if [ -d "$SINK_DIR" ]; then
  exit 0
fi

mkdir -p "$SINK_DIR"
cd "$SINK_DIR"

cat > sink.py <<'PY'
"""A tiny SMTP sink. Usage: python3 sink.py <port> <directory>

Accepts every message offered to it on 127.0.0.1, writes each one to
<directory>/NNNN.eml with Unix line endings, appends a line per message to
<directory>/envelope.log, and prints what it accepted. It speaks only the part
of SMTP that a client needs to deliver a message, and it never forwards
anything anywhere.
"""
import os
import socket
import sys

port = int(sys.argv[1])
outdir = sys.argv[2]
os.makedirs(outdir, exist_ok=True)

server = socket.socket(socket.AF_INET, socket.SOCK_STREAM)
server.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1)
server.bind(("127.0.0.1", port))
server.listen(5)
print("sink listening on 127.0.0.1:%d, writing to %s" % (port, outdir), flush=True)

# carry on from the messages already there, so a sink started a second time adds to the
# directory instead of writing over the first run
count = 0
for name in os.listdir(outdir):
    stem = name[:-4]
    if name.endswith(".eml") and stem.isdigit():
        count = max(count, int(stem))
while True:
    conn, _ = server.accept()
    stream = conn.makefile("rwb")

    def reply(text):
        stream.write((text + "\r\n").encode())
        stream.flush()

    reply("220 sink.yard.example ESMTP ready")
    sender = ""
    rcpts = []
    while True:
        line = stream.readline()
        if not line:
            break
        command = line.decode("utf-8", "replace").rstrip("\r\n")
        upper = command.upper()
        if upper.startswith("EHLO"):
            reply("250-sink.yard.example")
            reply("250 SIZE 10485760")
        elif upper.startswith("HELO"):
            reply("250 sink.yard.example")
        elif upper.startswith("MAIL FROM:"):
            sender = command[10:].strip()
            reply("250 2.1.0 sender accepted")
        elif upper.startswith("RCPT TO:"):
            rcpts.append(command[8:].strip())
            reply("250 2.1.5 recipient accepted")
        elif upper == "DATA":
            reply("354 end with a single dot")
            body = []
            while True:
                part = stream.readline()
                if not part or part in (b".\r\n", b".\n"):
                    break
                if part.startswith(b".."):
                    part = part[1:]
                # SMTP ends every line with CR LF; files on disk end them with LF, and so do the
                # mailboxes git reads, so the carriage returns come off here
                body.append(part.replace(b"\r\n", b"\n"))
            count += 1
            name = "%04d.eml" % count
            with open(os.path.join(outdir, name), "wb") as handle:
                handle.write(b"".join(body))
            with open(os.path.join(outdir, "envelope.log"), "a") as log:
                log.write("%s from %s to %s\n" % (name, sender, " ".join(rcpts)))
            print("accepted %s from %s to %s" % (name, sender, " ".join(rcpts)), flush=True)
            reply("250 2.0.0 stored as " + name)
            sender = ""
            rcpts = []
        elif upper == "RSET":
            sender = ""
            rcpts = []
            reply("250 2.0.0 reset")
        elif upper == "NOOP":
            reply("250 2.0.0 nothing to do")
        elif upper == "QUIT":
            reply("221 2.0.0 bye")
            break
        else:
            reply("502 5.5.1 not implemented")
    stream.close()
    conn.close()
PY

git init -q -b main book
cd "$SINK_DIR/book"
git config set --local user.name 'Day Baker'
git config set --local user.email day@yard.example

printf '%s\n' \
  'The yard opens at five.' \
  'The gate is locked at nine.' \
  'The compost goes out on Thursday.' \
  > yard.md
printf 'Deck oven: 40 minutes\nRack oven: 25 minutes\n' > oven.md
git add .
GIT_AUTHOR_DATE='2026-09-20T07:00:00+00:00' GIT_COMMITTER_DATE='2026-09-20T07:00:00+00:00' \
  git commit -q -m 'Start the yard book'

git switch -q -c series
printf 'Stall 1: bread\nStall 2: jam\n' > stalls.md
git add stalls.md
GIT_AUTHOR_DATE='2026-09-21T07:00:00+00:00' GIT_COMMITTER_DATE='2026-09-21T07:00:00+00:00' \
  git commit -q -m 'Add the stall list'

printf 'Stall 3: cheese\n' >> stalls.md
GIT_AUTHOR_NAME='Night Baker' GIT_AUTHOR_EMAIL='night@yard.example' \
GIT_AUTHOR_DATE='2026-09-22T07:00:00+00:00' GIT_COMMITTER_DATE='2026-09-22T07:00:00+00:00' \
  git commit -q -a -m 'Add the cheese stall

The cheesemonger asked for a corner near the door.

Signed-off-by: Night Baker <night@yard.example>'

sed -i '1s/five/half past four/' yard.md
GIT_AUTHOR_DATE='2026-09-23T07:00:00+00:00' GIT_COMMITTER_DATE='2026-09-23T07:00:00+00:00' \
  git commit -q -a -m 'Open the yard earlier'

git switch -q main
git config set --local branch.series.description 'Lay out the market stalls

The cheese stall needs a corner, and the opening time moves with it.'
git switch -q series
