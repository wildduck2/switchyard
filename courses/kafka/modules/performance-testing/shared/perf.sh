# Helpers for this module's task setups. Every one is safe to run twice.
#   labdir DIR             empty and recreate /home/learner/lab/DIR (the reset leaves ~/lab empty)
#   ftopic NAME P [OPTS]   delete NAME on localhost:9092, wait until it is gone, create it with P
#                          partitions and any further kafka-topics.sh options, wait until every
#                          partition answers
#   fill TOPIC N SIZE      write N records of SIZE bytes to TOPIC on localhost:9092
#   trogdor_down           stop every Trogdor agent and coordinator, wait until they are gone
#   cluster_up             start klab's three-node cluster unless it runs, and any node left stopped
#   ctopic NAME OPTS...    like ftopic, on the cluster, waiting until no partition is under-replicated
B=localhost:9092
B3=localhost:9092,localhost:9192,localhost:9292
labdir() {
  rm -rf "/home/learner/lab/$1"
  mkdir -p "/home/learner/lab/$1"
}
ftopic() {
  t=$1; p=$2; shift 2
  kafka-topics.sh --bootstrap-server $B --delete --if-exists --topic "$t" >/dev/null 2>&1 || true
  i=0
  while [ "$i" -lt 30 ] && kafka-topics.sh --bootstrap-server $B --list 2>/dev/null | grep -qx "$t"; do
    i=$((i + 1)); sleep 1
  done
  kafka-topics.sh --bootstrap-server $B --create --if-not-exists --topic "$t" --partitions "$p" "$@" >/dev/null 2>&1 || true
  i=0
  while [ "$i" -lt 30 ] && [ "$(kafka-get-offsets.sh --bootstrap-server $B --topic "$t" 2>/dev/null | grep -c "^$t:")" != "$p" ]; do
    i=$((i + 1)); sleep 1
  done
}
fill() {
  kafka-producer-perf-test.sh --bootstrap-server $B --topic "$1" --num-records "$2" --record-size "$3" \
    --throughput -1 >/dev/null 2>&1 || true
}
trogdor_down() {
  pkill -f '[t]rogdor[.](coordinator[.]Coordinator|agent[.]Agent)' 2>/dev/null || true
  i=0
  while [ "$i" -lt 30 ] && pgrep -f '[t]rogdor[.](coordinator[.]Coordinator|agent[.]Agent)' >/dev/null; do
    i=$((i + 1)); sleep 1
  done
}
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
