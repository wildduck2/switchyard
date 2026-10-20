#!/bin/sh
# Builds a repository with every binary helper file Git writes for a packed
# history - two packs with their indexes and reverse indexes, a commit-graph
# with Bloom filters and a multi-pack-index - plus the chunk-audit.sh inspector
# the lesson reads those files with.
# AUDIT_DIR - where to build it
set -e
D="${AUDIT_DIR:?AUDIT_DIR is required}"
if [ -d "$D" ]; then exit 0; fi
mkdir -p "$D"; cd "$D"
cat > chunk-audit.sh <<'AUDIT'
#!/bin/sh
# Prints the header of a binary file Git writes into the object store, and for
# the chunk-based formats the chunk table as well. Every field is read with od.
# Usage: sh chunk-audit.sh <file>
f="${1:?usage: chunk-audit.sh <file>}"
be() { od -An -tu"$2" -N"$2" -j "$1" --endian=big "$f" | tr -d ' '; }
hex() { od -An -tx1 -N4 "$f" | tr -d ' \n'; }
text() { dd if="$f" bs=1 skip="$1" count=4 2>/dev/null; }

table() {               # the chunk table: (C+1) rows of twelve bytes
  row="$1"; n="$2"; i=0
  printf '%-6s %8s %8s\n' chunk offset length
  while [ "$i" -lt "$n" ]; do
    printf '%-6s %8d %8d\n' "$(text "$row")" "$(be $((row + 4)) 8)" \
      "$(( $(be $((row + 16)) 8) - $(be $((row + 4)) 8) ))"
    row=$((row + 12)); i=$((i + 1))
  done
  printf '%-6s %8d\n' end "$(be $((row + 4)) 8)"
}

case "$(hex)" in
  43475048)             # CGPH
    printf 'format:  commit-graph\nversion: %s\nhash:    %s\nchunks:  %s\n' \
      "$(be 4 1)" "$(be 5 1)" "$(be 6 1)"
    table 8 "$(be 6 1)" ;;
  4d494458)             # MIDX
    printf 'format:  multi-pack-index\nversion: %s\nhash:    %s\nchunks:  %s\npacks:   %s\n' \
      "$(be 4 1)" "$(be 5 1)" "$(be 6 1)" "$(be 8 4)"
    table 12 "$(be 6 1)" ;;
  5041434b)             # PACK
    printf 'format:  pack\nversion: %s\nobjects: %s\n' "$(be 4 4)" "$(be 8 4)" ;;
  ff744f63)             # the four bytes \377tOc
    printf 'format:  pack index\nversion: %s\nobjects: %s\n' "$(be 4 4)" "$(be 1028 4)" ;;
  52494458)             # RIDX
    printf 'format:  reverse index\nversion: %s\nhash:    %s\n' "$(be 4 4)" "$(be 8 4)" ;;
  44495243)             # DIRC
    printf 'format:  index\nversion: %s\nentries: %s\n' "$(be 4 4)" "$(be 8 4)" ;;
  *) printf 'format:  unknown (first four bytes %s)\n' "$(hex)"; exit 1 ;;
esac
AUDIT
git init -q -b main yard
cd yard
git config set --local user.name "Day Baker"
git config set --local user.email day@yard.example
c() { GIT_AUTHOR_DATE="$1" GIT_COMMITTER_DATE="$1" git commit -q -m "$2"; }
mkdir -p notes
printf 'The yard ledger\n' > ledger.md
printf 'The mill\n' > mill.md
printf 'Notes\n' > notes/book.md
git add .
c '2026-09-01T07:00:00+00:00' 'yard: open the books'
i=1
while [ "$i" -le 19 ]; do
  case $((i % 3)) in
    0) f=ledger.md ;;
    1) f=mill.md ;;
    *) f=notes/book.md ;;
  esac
  printf 'entry %02d\n' "$i" >> "$f"
  git add "$f"
  c "2026-09-$(printf '%02d' $((i + 1)))T07:00:00+00:00" "yard: entry $i"
  i=$((i + 1))
done
git rev-list --objects main~10 | git pack-objects --delta-base-offset .git/objects/pack/pack > /dev/null
git rev-list --objects main '^main~10' | git pack-objects --delta-base-offset .git/objects/pack/pack > /dev/null
git prune-packed
git commit-graph write --reachable --changed-paths
git multi-pack-index write
