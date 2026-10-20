# A repository and four small programs, for practising clean and smudge filters.
# FILTER_DIR is the learner's working folder. It holds book, a repository with no .gitattributes,
# and tools: stamp.py, which collapses and expands a keyword so that the stored file never holds
# the expanded form; spaces.py, a one-way filter that turns leading tabs into spaces; broken.sh,
# which fails on purpose, for the lesson about filter.<name>.required; and stamp-process.py, the
# same stamp conversion written as a long-running process filter, which is how Git LFS and every
# other filter that cares about speed is built.
# The commit has a fixed date, identity and content, so every hash is the same for everybody.
# An existing working folder is left alone, so pressing the setup button twice cannot rebuild a
# repository under a solution.
set -eu
: "${FILTER_DIR:=/home/learner/lab/attributes-and-portability/filters}"
if [ -d "$FILTER_DIR" ]; then
  exit 0
fi

mkdir -p "$FILTER_DIR/tools"
cd "$FILTER_DIR"

cat > tools/stamp.py <<'PYEOF'
#!/usr/bin/env python3
"""Collapse or expand the $Yard$ keyword. Usage: stamp.py clean|smudge

A filter reads the file on standard input and writes it on standard output.
clean runs on the way into the object database and expands nothing: it replaces
whatever is between the dollar signs with nothing at all, so that the stored
file is the same whoever commits it. smudge runs on the way out into the
working tree and fills the keyword in.

The pair has to round-trip: clean(smudge(x)) must equal x for every x the
repository stores, or Git will report the file as modified the moment it is
checked out.
"""
import re
import sys

mode = sys.argv[1]
text = sys.stdin.read()
if mode == "clean":
    sys.stdout.write(re.sub(r"\$Yard:[^$]*\$", "$Yard$", text))
elif mode == "smudge":
    sys.stdout.write(text.replace("$Yard$", "$Yard: the yard book, 2026 edition $"))
else:
    sys.stderr.write("stamp.py: expected clean or smudge, got %s\n" % mode)
    sys.exit(2)
PYEOF

cat > tools/spaces.py <<'PYEOF'
#!/usr/bin/env python3
"""Turn leading tabs into four spaces. A clean filter with no smudge half.

Nothing undoes this on the way out, which is the point: the project has decided
what it stores, and a contributor who indents with tabs gets spaces committed
without having to think about it.
"""
import re
import sys

for line in sys.stdin:
    sys.stdout.write(re.sub(r"^\t+", lambda m: "    " * len(m.group(0)), line))
PYEOF

cat > tools/broken.sh <<'SHEOF'
#!/bin/sh
# A filter that fails, for the lesson about what Git does when one does.
echo "broken.sh: this filter is not available on this machine" >&2
exit 1
SHEOF

cat > tools/stamp-process.py <<'PYEOF'
#!/usr/bin/env python3
"""The stamp filter again, as a long-running process filter.

Git starts one of these per repository and talks to it over its standard input
and output for the life of the command, instead of starting a new program for
every file. The wire format is the pkt-line: four hexadecimal digits giving the
length of the packet including those four digits, then the payload. The length
0000 is a flush, which ends a list.

The conversation is a handshake, then a capability exchange, then one exchange
per file: a few key=value lines, a flush, the content in packets, a flush; and
back, a status line, a flush, the converted content, a flush, and one more
flush for the final status.
"""
import re
import sys

stdin = sys.stdin.buffer
stdout = sys.stdout.buffer


def read_packet():
    """One packet: None for a flush, otherwise its payload as bytes."""
    header = stdin.read(4)
    if len(header) < 4:
        sys.exit(0)
    length = int(header, 16)
    if length == 0:
        return None
    return stdin.read(length - 4)


def read_list():
    """Every packet up to the next flush."""
    items = []
    while True:
        packet = read_packet()
        if packet is None:
            return items
        items.append(packet)


def write_packet(payload):
    stdout.write(b"%04x" % (len(payload) + 4) + payload)


def flush():
    stdout.write(b"0000")
    stdout.flush()


# the handshake: Git says who it is and which version it speaks, and so do we
welcome = read_list()
if b"git-filter-client\n" not in welcome:
    sys.exit("stamp-process.py: not a filter handshake")
write_packet(b"git-filter-server\n")
write_packet(b"version=2\n")
flush()

# the capabilities Git offers, and the two we answer to
read_list()
write_packet(b"capability=clean\n")
write_packet(b"capability=smudge\n")
flush()

while True:
    headers = {}
    for item in read_list():
        key, _, value = item.decode().rstrip("\n").partition("=")
        headers[key] = value
    if not headers:
        break
    content = b"".join(read_list())

    if headers.get("command") == "clean":
        result = re.sub(rb"\$Yard:[^$]*\$", b"$Yard$", content)
    else:
        result = content.replace(b"$Yard$", b"$Yard: the yard book, 2026 edition $")

    write_packet(b"status=success\n")
    flush()
    if result:
        write_packet(result)
    flush()
    flush()
PYEOF

chmod 755 tools/stamp.py tools/spaces.py tools/broken.sh tools/stamp-process.py

git init -q -b main book
cd "$FILTER_DIR/book"
git config set --local user.name 'Day Baker'
git config set --local user.email day@yard.example

printf '# The yard book\n\nBuilt from: $Yard$\n\nThe yard opens at five.\nThe gate is locked at nine.\n' > yard.md
printf '\tKeep the gate shut.\n\tSweep the yard on Thursday.\n\tEmpty the bins on Friday.\n' > rules.txt

git add .
GIT_AUTHOR_DATE='2026-09-20T07:00:00+00:00' GIT_COMMITTER_DATE='2026-09-20T07:00:00+00:00' \
  git commit -q -m 'Start the yard book'
