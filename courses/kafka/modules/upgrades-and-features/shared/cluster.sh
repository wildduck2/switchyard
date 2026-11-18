# The three-node cluster for the drill. Include old.sh first: the scratch node is stopped before
# klab starts or stops anything.
#   cluster_up            start klab's cluster unless one runs, then start any node left stopped
#   fresh_cluster         stop klab's cluster if one runs and start a new one, so every node log
#                         has exactly one "Kafka Server started" line
#   ctopic NAME OPTS...   delete NAME, wait until it is gone, create it with the kafka-topics.sh
#                         options given, and wait until no partition of it is under-replicated
#   qleader               the id of the KRaft quorum's leader, or nothing while there is none
# All are safe to run twice.
B3=localhost:9092,localhost:9192,localhost:9292
Q3=localhost:9093,localhost:9193,localhost:9293
cluster_up() {
  old_stop
  klab status | grep -q '^cluster node' || klab cluster >/dev/null
  for n in 1 2 3; do
    klab status | grep -q "^cluster node $n:" || klab start "$n" >/dev/null
  done
}
fresh_cluster() {
  old_stop
  if klab status | grep -q '^cluster node'; then klab stop >/dev/null; fi
  klab cluster >/dev/null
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
qleader() {
  kafka-metadata-quorum.sh --bootstrap-controller $Q3 describe --status 2>/dev/null | awk '/^LeaderId:/ {print $2}'
}
