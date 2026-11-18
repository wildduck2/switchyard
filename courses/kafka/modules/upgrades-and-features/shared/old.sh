# The module's scratch node "old": one combined node, id 8, broker localhost:9492, controller
# localhost:9493, config in ~/lab/old, data in /var/lib/klab/old/data, a 192 MB heap.
# A running node writes its logs all the time, and a task's setup must leave ~/lab the same when it
# runs twice, so they go in /var/lib/klab/old/logs; ~/lab/old/logs links there, so the lessons'
# paths work. klab stop waits only for the nodes klab starts, the ones whose config file is under
# /var/lib/klab, so a LOG_DIR there never makes it wait for this node. The sandbox reset empties
# /var/lib/klab.
#   old_reset          stop it if it runs, empty ~/lab/old and /var/lib/klab/old
#   old_config         write its config
#   old_format REL     format it as a standalone controller at release REL (4.0, 3.9 ...)
#   old_start          start it unless it runs, and wait for "Kafka Server started"
#   old_stop           stop it cleanly unless it is stopped, and wait until it is gone
#   old_level FEATURE  the feature's last level in its metadata (checkpoint, then log), read from disk
# All are safe to run twice.
O=/home/learner/lab/old
OD=/var/lib/klab/old
OL=$OD/logs
old_stop() {
  pgrep -f 'lab/[o]ld/server.properties' >/dev/null || return 0
  kafka-server-stop.sh --node-id=8 >/dev/null 2>&1 || true
  timeout 60 sh -c 'while pgrep -f "lab/[o]ld/server.properties" >/dev/null; do sleep 1; done' \
    || pkill -KILL -f 'lab/[o]ld/server.properties' || true
}
# ~/lab/old, and its logs link unless something is there already
old_dirs() {
  mkdir -p $O $OL
  [ -e $O/logs ] || [ -L $O/logs ] || ln -s $OL $O/logs
}
old_reset() {
  old_stop
  rm -rf $O $OD
  old_dirs
}
old_config() {
  old_dirs
  cat > $O/server.properties <<'CONF'
process.roles=broker,controller
node.id=8
listeners=PLAINTEXT://localhost:9492,CONTROLLER://localhost:9493
advertised.listeners=PLAINTEXT://localhost:9492,CONTROLLER://localhost:9493
listener.security.protocol.map=PLAINTEXT:PLAINTEXT,CONTROLLER:PLAINTEXT
controller.listener.names=CONTROLLER
inter.broker.listener.name=PLAINTEXT
controller.quorum.bootstrap.servers=localhost:9493
log.dirs=/var/lib/klab/old/data
offsets.topic.replication.factor=1
transaction.state.log.replication.factor=1
transaction.state.log.min.isr=1
share.coordinator.state.topic.replication.factor=1
share.coordinator.state.topic.min.isr=1
CONF
}
old_format() {
  [ -f $OD/data/meta.properties ] && return 0
  kafka-storage.sh format --standalone --release-version "$1" -t "$(kafka-storage.sh random-uuid)" -c $O/server.properties >/dev/null
}
old_start() {
  pgrep -f 'lab/[o]ld/server.properties' >/dev/null && return 0
  mkdir -p $OL
  # Count start lines in server.log and its hourly rolls, so a roll during the start is no miss.
  n0=$(cat $OL/server.log* 2>/dev/null | grep -c 'Kafka Server started')
  KAFKA_HEAP_OPTS="-Xmx192m -Xms192m" LOG_DIR=$OL kafka-server-start.sh -daemon $O/server.properties
  timeout 90 sh -c "until [ \$(cat $OL/server.log* 2>/dev/null | grep -c 'Kafka Server started') -gt $n0 ]; do sleep 1; done"
}
old_level() {
  m=$OD/data/__cluster_metadata-0
  for f in $m/00000000000000000000-0000000000.checkpoint $(ls $m/*.log 2>/dev/null); do
    [ -f "$f" ] && kafka-dump-log.sh --cluster-metadata-decoder --files "$f" 2>/dev/null
  done | grep -o "\"name\":\"$1\",\"featureLevel\":[0-9]*" | tail -1 | sed 's/.*://'
}
