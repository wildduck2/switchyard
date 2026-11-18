# Helpers for this module's task setups. Every one is safe to run twice.
#   cluster_up            start klab's three-node cluster unless one runs, then start any node left stopped
#   fresh_cluster         stop klab's cluster if one runs and start a new one, so every node log has one start
#   ctopic NAME OPTS...   delete NAME, wait until it is gone, create it with the kafka-topics.sh options
#                         given, and wait until every partition has all its replicas in the ISR
#   labdir DIR            make /home/learner/lab/DIR (the reset leaves ~/lab empty)
#   hand_down             stop the hand-built nodes of the first lesson (~/lab/cluster, ~/lab/fix), if any run
#   default_up            start the course's default node unless it runs, and wait until it answers
B3=localhost:9092,localhost:9192,localhost:9292
cluster_up() {
  hand_down
  klab status | grep -q '^cluster node' || klab cluster >/dev/null
  for n in 1 2 3; do
    klab status | grep -q "^cluster node $n:" || klab start "$n" >/dev/null
  done
}
fresh_cluster() {
  hand_down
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
labdir() { mkdir -p "/home/learner/lab/$1"; }
hand_down() {
  pkill -f 'kafka\.Kafka /home/learner/lab/' 2>/dev/null || true
  timeout 90 sh -c 'while pgrep -f "kafka[.]Kafka /home/learner/lab/" >/dev/null; do sleep 1; done' \
    || pkill -KILL -f 'kafka\.Kafka /home/learner/lab/' 2>/dev/null || true
}
default_up() {
  hand_down
  if klab status | grep -q '^cluster node'; then klab stop >/dev/null; fi
  /usr/local/lib/sandbox/start.d/kafka
}
# hand_configs DIR: write the first lesson's three combined-node configs into DIR/n1..n3 (brokers
# 9692, 9792, 9892, controllers 9693, 9793, 9893, ids 1-3, a static quorum), with empty data and logs
hand_configs() {
  for n in 1 2 3; do
    p=$((9592 + n * 100))
    mkdir -p "$1/n$n/data" "$1/n$n/logs"
    printf '%s\n' "process.roles=broker,controller" "node.id=$n" \
      "controller.quorum.voters=1@localhost:9693,2@localhost:9793,3@localhost:9893" \
      "listeners=PLAINTEXT://localhost:$p,CONTROLLER://localhost:$((p + 1))" \
      "advertised.listeners=PLAINTEXT://localhost:$p" "controller.listener.names=CONTROLLER" \
      "listener.security.protocol.map=CONTROLLER:PLAINTEXT,PLAINTEXT:PLAINTEXT" \
      "inter.broker.listener.name=PLAINTEXT" "log.dirs=$1/n$n/data" \
      "default.replication.factor=3" "min.insync.replicas=2" >"$1/n$n/server.properties"
  done
}
# fragile_offline: the last lesson's scene. The topic fragile has one partition on nodes 2 and 3
# (2 preferred) and replication throttled to 1 KB/s. Node 3 is stopped, 20,000 records of 1,000
# bytes go to node 2 alone, node 3 comes back unable to catch up, and node 2 stops: the partition is
# left with no leader and one live replica, node 3, outside the ISR. One node is down at a time.
fragile_offline() {
  cluster_up
  kafka-configs.sh --bootstrap-server $B3 --alter --entity-type brokers --entity-default \
    --add-config leader.replication.throttled.rate=1024,follower.replication.throttled.rate=1024 >/dev/null
  ctopic fragile --replica-assignment 2:3 --config min.insync.replicas=1 \
    --config 'leader.replication.throttled.replicas=*' --config 'follower.replication.throttled.replicas=*'
  klab kill 3 >/dev/null
  yes "$(printf '%01000d' 0)" | head -n 20000 | kcat -b $B3 -P -t fragile 2>/dev/null
  i=0
  until kafka-get-offsets.sh --bootstrap-server $B3 --topic fragile 2>/dev/null | grep -qx 'fragile:0:20000' || [ $i -ge 60 ]; do
    i=$((i + 1)); sleep 1
  done
  klab start 3 >/dev/null
  klab kill 2 >/dev/null
}
