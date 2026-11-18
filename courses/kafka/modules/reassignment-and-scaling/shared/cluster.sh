# Helpers for this module's task setups. Every one is safe to run twice.
#   cluster_up            start klab's three-node cluster unless one runs, then start any node left stopped
#   ctopic NAME OPTS...   delete NAME, wait until it is gone, create it with the kafka-topics.sh options
#                         given, and wait until every partition has all its replicas in the ISR
#   fill TOPIC N SIZE     write N records of SIZE bytes to TOPIC with acks=all
#   labdir DIR            make /home/learner/lab/DIR (the reset leaves ~/lab empty)
#   settled               wait up to 120 s until no partition reassignment is active
#   no_moves              cancel every reassignment still running, with a plan built from --list (the
#                         cancel also clears the throttles it set), then wait as settled does
#   unthrottle            remove the reassignment throttles from every broker
#   uncordon              remove cordoned.log.dirs from every broker
#   second_dir            give node 3 a second log directory, /var/lib/klab/n3/data2 (restarts node 3)
#   unracked              take broker.rack out of every node's config (rolling restart, one node at a time)
#   throttled_move        bulk on nodes 1 and 2 with 20 MB, and a reassignment of bulk-0 to [1,3] running at
#                         10 kB/s; the plan is ~/lab/throttle/move.json, the rollback ~/lab/throttle/rollback.json.
#                         The throttle lets the copy through in bursts of up to 1 MiB (replica.fetch.max.bytes)
#                         every few seconds, faster on average than 10 kB/s, so 20 MB keeps the move running
#                         for minutes, long enough for a learner to cancel it
B3=localhost:9092,localhost:9192,localhost:9292
L=/var/lib/klab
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
fill() {
  kafka-producer-perf-test.sh --bootstrap-server $B3 --topic "$1" --num-records "$2" --record-size "$3" \
    --throughput -1 --command-property acks=all >/dev/null 2>&1 || true
}
labdir() { mkdir -p "/home/learner/lab/$1"; }
settled() {
  i=0
  until kafka-reassign-partitions.sh --bootstrap-server $B3 --list 2>/dev/null | grep -q '^No partition reassignments found'; do
    i=$((i + 1)); [ "$i" -ge 60 ] && break; sleep 2
  done
}
no_moves() {
  f=$(mktemp)
  kafka-reassign-partitions.sh --bootstrap-server $B3 --list 2>/dev/null \
    | sed -n 's/^\(.*\)-\([0-9]*\): replicas: \([0-9,]*\)[.].*/{"topic":"\1","partition":\2,"replicas":[\3]}/p' \
    | paste -sd, - | sed 's/.*/{"version":1,"partitions":[&]}/' > "$f"
  if grep -q '"topic"' "$f"; then
    kafka-reassign-partitions.sh --bootstrap-server $B3 --reassignment-json-file "$f" --cancel >/dev/null 2>&1 || true
  fi
  rm -f "$f"
  settled
}
unthrottle() {
  for b in 1 2 3; do
    for c in leader.replication.throttled.rate follower.replication.throttled.rate replica.alter.log.dirs.io.max.bytes.per.second; do
      kafka-configs.sh --bootstrap-server $B3 --alter --entity-type brokers --entity-name "$b" --delete-config "$c" >/dev/null 2>&1 || true
    done
  done
}
uncordon() {
  for b in 1 2 3; do
    kafka-configs.sh --bootstrap-server $B3 --alter --entity-type brokers --entity-name "$b" --delete-config cordoned.log.dirs >/dev/null 2>&1 || true
  done
}
second_dir() {
  p=$L/n3/server.properties
  grep -q '^log.dirs=.*data2' "$p" && return 0
  klab kill 3 >/dev/null 2>&1 || true
  mkdir -p "$L/n3/data2"
  sed -i "s|^log.dirs=.*|log.dirs=$L/n3/data,$L/n3/data2|" "$p"
  kafka-storage.sh format --cluster-id "$(sed -n 's/^cluster.id=//p' "$L/n3/data/meta.properties")" \
    --config "$p" --ignore-formatted >/dev/null 2>&1 || true
  klab start 3 >/dev/null
}
unracked() {
  for n in 1 2 3; do
    p=$L/n$n/server.properties
    grep -q '^broker.rack=' "$p" || continue
    klab kill "$n" >/dev/null 2>&1 || true
    sed -i '/^broker.rack=/d' "$p"
    klab start "$n" >/dev/null
  done
}
throttled_move() {
  labdir throttle
  ctopic bulk --replica-assignment 1:2
  unthrottle
  fill bulk 40000 500
  # --execute refuses while any other reassignment runs in the cluster
  settled
  f=/home/learner/lab/throttle
  printf '%s\n' '{"version":1,"partitions":[{"topic":"bulk","partition":0,"replicas":[1,3]}]}' > $f/move.json
  printf '%s\n' '{"version":1,"partitions":[{"topic":"bulk","partition":0,"replicas":[1,2]}]}' > $f/rollback.json
  kafka-reassign-partitions.sh --bootstrap-server $B3 --reassignment-json-file $f/move.json --execute --throttle 10000 >/dev/null 2>&1 || true
}
