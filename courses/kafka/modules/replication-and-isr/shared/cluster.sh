# Helpers for this module's task setups. Every one is safe to run twice.
#   cluster_up            start klab's three-node cluster unless one runs, then start any node left stopped
#   ctopic NAME OPTS...   delete NAME, wait until it is gone, create it with the kafka-topics.sh options
#                         given, and wait until every partition has all its replicas in the ISR
#   labdir DIR            make /home/learner/lab/DIR (the reset leaves ~/lab empty)
B3=localhost:9092,localhost:9192,localhost:9292
cluster_up() {
  klab status | grep -q '^cluster node' || klab cluster >/dev/null
  for n in 1 2 3; do
    klab status | grep -q "^cluster node $n:" || klab start "$n" >/dev/null
  done
}
ctopic() {
  t=$1; shift
  kafka-topics.sh --bootstrap-server $B3 --delete --if-exists --topic "$t" >/dev/null 2>&1 || true
  i=0
  while [ "$i" -lt 30 ] && kafka-topics.sh --bootstrap-server $B3 --list 2>/dev/null | grep -qx "$t"; do
    i=$((i + 1)); sleep 1
  done
  kafka-topics.sh --bootstrap-server $B3 --create --if-not-exists --topic "$t" "$@" >/dev/null 2>&1 || true
  i=0
  while [ "$i" -lt 60 ]; do
    d=$(kafka-topics.sh --bootstrap-server $B3 --describe --topic "$t" 2>/dev/null | grep 'Partition:')
    [ -n "$d" ] && [ -z "$(kafka-topics.sh --bootstrap-server $B3 --describe --topic "$t" --under-replicated-partitions 2>/dev/null)" ] && break
    i=$((i + 1)); sleep 1
  done
}
labdir() { mkdir -p "/home/learner/lab/$1"; }
