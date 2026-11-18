# Helpers for the cluster tasks. cluster_up starts klab's three-node cluster unless one runs, then
# starts any node a lesson left stopped. topic3 NAME MIN-ISR deletes and recreates a one-partition
# topic with three replicas and that min.insync.replicas, and waits until all three replicas are in
# sync. Both are safe to run twice.
B3=localhost:9092,localhost:9192,localhost:9292
cluster_up() {
  klab status | grep -q '^cluster node' || klab cluster >/dev/null
  for n in 1 2 3; do
    klab status | grep -q "^cluster node $n:" || klab start "$n" >/dev/null
  done
}
topic3() {
  kafka-topics.sh --bootstrap-server $B3 --delete --if-exists --topic "$1" >/dev/null 2>&1 || true
  i=0
  while [ "$i" -lt 30 ] && kafka-topics.sh --bootstrap-server $B3 --list 2>/dev/null | grep -qx "$1"; do
    i=$((i + 1)); sleep 1
  done
  kafka-topics.sh --bootstrap-server $B3 --create --if-not-exists --topic "$1" --partitions 1 \
    --replication-factor 3 --config min.insync.replicas="$2" >/dev/null 2>&1 || true
  i=0
  while [ "$i" -lt 60 ] && ! kafka-topics.sh --bootstrap-server $B3 --describe --topic "$1" 2>/dev/null | grep -Eq 'Isr: [0-9],[0-9],[0-9]'; do
    i=$((i + 1)); sleep 1
  done
}
