# install_programs writes the lab's two programs, ~/lab/patterns/handle and ~/lab/patterns/pass,
# exactly as the lessons build them, and empties their logs. Safe to run twice.
install_programs() {
  mkdir -p /home/learner/lab/patterns
  rm -f /home/learner/lab/patterns/down /home/learner/lab/patterns/handled.txt /home/learner/lab/patterns/attempts.log
  cat > /home/learner/lab/patterns/handle <<'EOF'
#!/bin/sh
# handle VALUE: the lab's business logic.
# Exit 0: done. Exit 1: this value can never succeed. Exit 75: try again later.
d="$HOME/lab/patterns"
tries=$(grep -cx -- "$1" "$d/attempts.log" 2>/dev/null)
echo "$1" >> "$d/attempts.log"
case "$1" in
  BAD*) echo "permanent: cannot parse $1" >&2; exit 1 ;;
  TEMP*) [ "${tries:-0}" -ge 1 ] || { echo "transient: timeout on $1" >&2; exit 75; } ;;
esac
if [ -e "$d/down" ]; then echo "transient: stock service down" >&2; exit 75; fi
echo "$1" >> "$d/handled.txt"
EOF
  cat > /home/learner/lab/patterns/pass <<'EOF'
#!/bin/sh
# pass SOURCE GROUP RETRY ATTEMPT DELAY DLT
# One bounded pass over partition 0 of SOURCE as the group GROUP. Each record waits until it
# is DELAY seconds old, then goes to handle. A transient failure (exit 75) is produced to RETRY,
# any other failure to DLT, with headers saying where it came from and which attempt failed.
# After the pass, the group commits the offset after the last record it read.
src=$1 group=$2 retry=$3 attempt=$4 delay=$5 dlt=$6
d="$HOME/lab/patterns"
b=localhost:9092
next=$(kafka-consumer-groups.sh --bootstrap-server $b --describe --group "$group" 2>/dev/null |
  awk -v t="$src" '$2 == t && $3 == 0 && $4 ~ /^[0-9]+$/ {print $4}')
kcat -b $b -C -t "$src" -p 0 -o "${next:-0}" -e -q -f '%o %T %k %s %h\n' > "$d/batch.txt"
[ -s "$d/batch.txt" ] || exit 0
while read -r o ts k v h; do
  due=$((ts / 1000 + delay - $(date +%s)))
  [ "$due" -gt 0 ] && sleep "$due"
  "$d/handle" "$v" 2> "$d/err.txt" && continue
  if [ $? -eq 75 ]; then to=$retry; else to=$dlt; fi
  otopic=$(printf '%s\n' "$h" | tr ',' '\n' | sed -n 's/^orig-topic=//p')
  ooffset=$(printf '%s\n' "$h" | tr ',' '\n' | sed -n 's/^orig-offset=//p')
  printf '%s\n' "$v" | kcat -b $b -P -t "$to" -k "$k" \
    -H orig-topic="${otopic:-$src}" -H orig-partition=0 -H orig-offset="${ooffset:-$o}" \
    -H attempt="$attempt" -H error="$(cat "$d/err.txt")"
done < "$d/batch.txt"
last=$(tail -n 1 "$d/batch.txt" | cut -d' ' -f1)
kafka-consumer-groups.sh --bootstrap-server $b --reset-offsets --group "$group" \
  --topic "$src:0" --to-offset $((last + 1)) --execute > /dev/null
EOF
  chmod +x /home/learner/lab/patterns/handle /home/learner/lab/patterns/pass
}
