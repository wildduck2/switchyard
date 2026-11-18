# install_worker DIR writes the lab's worker program to DIR/worker, exactly as the stuck-consumers
# lesson builds it, and empties its files. Safe to run twice.
install_worker() {
  mkdir -p "$1"
  rm -f "$1/handled.txt" "$1/batch.txt" "$1/worker.log"
  cat > "$1/worker" <<'PROG'
#!/bin/sh
# worker TOPIC GROUP: one pass over partition 0 of TOPIC as the consumer group GROUP.
# Each value must be a whole number; handled values are appended to handled.txt next to
# this program. The pass starts at the group's committed offset and commits the offset
# after the last record it handled. A value that is not a number stops the pass there.
t=$1 g=$2 b=localhost:9092
d=$(dirname "$0")
from=$(kafka-consumer-groups.sh --bootstrap-server $b --describe --group "$g" 2>/dev/null |
  awk -v t="$t" '$2 == t && $3 == 0 && $4 ~ /^[0-9]+$/ {print $4}')
from=${from:-0}
next=$from
kcat -b $b -C -t "$t" -p 0 -o "$from" -e -q -f '%o %s\n' > "$d/batch.txt"
status=0
while read -r o v; do
  case $v in
    ''|*[!0-9]*) echo "worker: cannot parse value '$v' at $t-0 offset $o" >&2; status=1; break ;;
  esac
  echo "$v" >> "$d/handled.txt"
  next=$((o + 1))
done < "$d/batch.txt"
kafka-consumer-groups.sh --bootstrap-server $b --reset-offsets --group "$g" --topic "$t:0" --to-offset "$next" --execute > /dev/null
echo "worker: committed $t-0 at offset $next"
exit $status
PROG
  chmod +x "$1/worker"
}
