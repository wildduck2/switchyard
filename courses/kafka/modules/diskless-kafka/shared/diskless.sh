# Helpers for this module's task setups. Every one is safe to run twice.
#   labdir DIR             make /home/learner/lab/DIR (the reset leaves ~/lab empty)
#   cluster_up             start klab's three-node cluster unless it runs, and any node left stopped
#   ctopic NAME OPTS...    on the cluster: delete NAME, wait until it is gone, create it with the
#                          kafka-topics.sh options given, wait until no partition is under-replicated
#   dtopic NAME OPTS...    the same on the default node, localhost:9092, waiting until it answers
B=localhost:9092
B3=localhost:9092,localhost:9192,localhost:9292
labdir() { mkdir -p "/home/learner/lab/$1"; }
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
dtopic() {
  t=$1; shift
  kafka-topics.sh --bootstrap-server $B --delete --if-exists --topic "$t" >/dev/null 2>&1 || true
  i=0
  while [ "$i" -lt 30 ] && kafka-topics.sh --bootstrap-server $B --list 2>/dev/null | grep -qx "$t"; do
    i=$((i + 1)); sleep 1
  done
  kafka-topics.sh --bootstrap-server $B --create --if-not-exists --topic "$t" "$@" >/dev/null 2>&1 || true
  i=0
  while [ "$i" -lt 30 ] && ! kafka-get-offsets.sh --bootstrap-server $B --topic "$t" 2>/dev/null | grep -q "^$t:"; do
    i=$((i + 1)); sleep 1
  done
}
