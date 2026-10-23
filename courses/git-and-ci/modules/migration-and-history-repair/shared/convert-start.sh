# A handover from an old system that exports its history as records, plus the two maps
# the departing team supplied and a converter that turns the records into a
# git fast-import stream. CONVERT_DIR is the working folder; nothing is imported yet.
set -eu
: "${CONVERT_DIR:=/home/learner/lab/migration-and-history-repair/convert}"
if [ -d "$CONVERT_DIR" ]; then
  exit 0
fi
mkdir -p "$CONVERT_DIR"
cd "$CONVERT_DIR"

cat > export.txt <<'TXT'
# the yard, exported from the old system: one record per change, ended by a lone dot
change 101
user jl
date 2026-08-03T09:00:00Z
branch trunk
file 100644 entry1.md entry 1
log the first entry
.
change 103
user pm
date 2026-08-05T09:00:00Z
branch trunk
file 100644 entry2.md entry 2
file 100644 entry1.md entry 1, revised
log a second entry, and a revision of the first
.
change 104
user pm
date 2026-08-06T09:00:00Z
branch rel 1.0
base 103
file 100644 notes.md the release notes
log start the release line
.
change 105
user jl
date 2026-08-07T09:00:00Z
branch trunk
file 100755 run.sh printf "the yard"
drop entry1.md
log a script, and the first entry retired
.
tag v1
on 103
user jl
date 2026-08-08T09:00:00Z
log the first release, cut at change 103
.
TXT

cat > authors.map <<'TXT'
# userid = name and address, agreed with the team that is leaving
jl = J Lerner <jl@example.invalid>
pm = P Mehra <pm@example.invalid>
TXT

cat > branches.map <<'TXT'
# the old branch name = the ref it becomes; rel 1.0 cannot keep its spelling
trunk = refs/heads/main
rel 1.0 = refs/heads/release-1.0
TXT

cat > convert.py <<'PY'
"""Turn the old system's export into a git fast-import stream on standard output.

usage: convert.py <export> <authors.map> <branches.map>
"""
import sys
from datetime import datetime, timezone

CONVERTER = "Import <import@example.invalid>"


def load_map(path):
    """Read a file of 'key = value' lines, ignoring blanks and comments."""
    out = {}
    for line in open(path):
        line = line.strip()
        if line and not line.startswith("#"):
            key, value = line.split("=", 1)
            out[key.strip()] = value.strip()
    return out


def records(path):
    """Yield one record at a time as a list of (key, value) pairs."""
    rec = []
    for line in open(path):
        line = line.rstrip("\n")
        if line == ".":
            if rec:
                yield rec
            rec = []
        elif line and not line.startswith("#"):
            key, _, value = line.partition(" ")
            rec.append((key, value))
    if rec:
        yield rec


def raw_date(text):
    """2026-08-03T09:00:00Z becomes fast-import's raw format: epoch and offset."""
    when = datetime.strptime(text, "%Y-%m-%dT%H:%M:%SZ").replace(tzinfo=timezone.utc)
    return "%d +0000" % int(when.timestamp())


def data(text):
    """Emit a data command in the exact byte count form the manual asks for.

    The payload ends with a newline, as a message and a text file both should,
    and the count covers it. The LF that ends the data line itself does not count.
    """
    payload = text + "\n"
    sys.stdout.write("data %d\n%s" % (len(payload.encode()), payload))


def main(export, authors_path, branches_path):
    authors = load_map(authors_path)
    branches = load_map(branches_path)
    marks = {}
    tips = {}
    mark = 0
    unmapped = 0

    for rec in records(export):
        field = {}
        for key, value in rec:
            field.setdefault(key, []).append(value)

        user = field["user"][0]
        who = authors.get(user)
        if who is None:
            who = "%s <%s@invalid>" % (user, user)
            unmapped += 1
        when = raw_date(field["date"][0])

        if "tag" in field:
            print("tag %s" % field["tag"][0])
            print("from :%d" % marks[field["on"][0]])
            print("tagger %s %s" % (who, when))
            data(field["log"][0])
            continue

        old = field["branch"][0]
        ref = branches.get(old)
        if ref is None:
            sys.exit("no mapping for branch: %s" % old)
        mark += 1
        print("commit %s" % ref)
        print("mark :%d" % mark)
        print("author %s %s" % (who, when))
        print("committer %s %s" % (CONVERTER, when))
        data(field["log"][0])
        if "base" in field:
            print("from :%d" % marks[field["base"][0]])
        elif ref in tips:
            print("from :%d" % tips[ref])
        for spec in field.get("file", []):
            mode, path, content = spec.split(" ", 2)
            print("M %s inline %s" % (mode, path))
            data(content)
        for path in field.get("drop", []):
            print("D %s" % path)
        marks[field["change"][0]] = mark
        tips[ref] = mark

    print("done")
    sys.stderr.write("converted %d changes, %d unmapped identities\n" % (len(marks), unmapped))


main(sys.argv[1], sys.argv[2], sys.argv[3])
PY
