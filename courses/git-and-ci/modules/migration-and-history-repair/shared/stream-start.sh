# Two fast-import streams and nothing else. yard.fi is a hand-written stream for a
# four-commit history with two branches and an annotated tag; odd.fi is the same
# stream with one mark reference changed to a mark that was never defined.
# STREAM_DIR is the working folder; no repository exists until the stream is fed in.
set -eu
: "${STREAM_DIR:=/home/learner/lab/migration-and-history-repair/stream}"
if [ -d "$STREAM_DIR" ]; then
  exit 0
fi
mkdir -p "$STREAM_DIR"
cd "$STREAM_DIR"

cat > yard.fi <<'FI'
blob
mark :1
data 8
entry 1

blob
mark :2
data <<EOT
entry 2
EOT

commit refs/heads/main
mark :10
author J Lerner <jl@example.invalid> 1785747600 +0000
committer J Lerner <jl@example.invalid> 1785747600 +0000
data <<EOT
yard: the first entry
EOT
M 100644 :1 entry1.md

commit refs/heads/main
mark :11
author P Mehra <pm@example.invalid> 1785920400 +0000
committer P Mehra <pm@example.invalid> 1785920400 +0000
data <<EOT
yard: a second entry and a script
EOT
from :10
M 100644 :2 entry2.md
M 100755 inline run.sh
data <<EOT
#!/bin/sh
printf "the yard\n"
EOT

commit refs/heads/rota
mark :12
author P Mehra <pm@example.invalid> 1786006800 +0000
committer P Mehra <pm@example.invalid> 1786006800 +0000
data <<EOT
rota: start the rota
EOT
from :10
M 100644 inline rota.md
data <<EOT
the rota
EOT

commit refs/heads/main
mark :13
author J Lerner <jl@example.invalid> 1786093200 +0000
committer J Lerner <jl@example.invalid> 1786093200 +0000
data <<EOT
yard: retire the first entry
EOT
from :11
D entry1.md

tag v1
from :11
tagger J Lerner <jl@example.invalid> 1786179600 +0000
data <<EOT
v1, cut at the second entry
EOT
FI

sed 's/^M 100644 :2 entry2.md$/M 100644 :99 entry2.md/' yard.fi > odd.fi
