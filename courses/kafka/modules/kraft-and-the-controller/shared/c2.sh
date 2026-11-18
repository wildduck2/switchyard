# Node 2 of this module: a controller-only node configured in ~/lab/c2, on localhost:9593, that joins
# the lab node's dynamic quorum. A running controller writes to its metadata log and its logs all the
# time, so those live in /var/lib/klab/c2, outside ~/lab, as klab's own nodes do; ~/lab/c2/data and
# ~/lab/c2/logs link there, so the lesson's paths work. c2_up stops a klab cluster if one runs, formats
# node 2 once with the lab's cluster ID, and starts it unless it runs. c2_voter_dir prints node 2's
# directory ID while it is a voter. c2_observer leaves it running as an observer, c2_voter as a voter,
# c2_down stops it. All are safe to run twice. The sandbox reset empties /var/lib/klab.
C2=/home/learner/lab/c2
V=/var/lib/klab/c2
QB=localhost:9093
c2_up() {
  if klab status 2>/dev/null | grep -q '^cluster node'; then klab stop >/dev/null; fi
  if [ ! -f $C2/data/meta.properties ]; then
    # a node 2 still running without its files leaves the voters before it stops, so node 1 keeps a majority
    if pgrep -f 'lab/[c]2/controller.properties' >/dev/null; then
      d=$(c2_voter_dir)
      if [ -n "$d" ]; then
        kafka-metadata-quorum.sh --bootstrap-controller $QB remove-controller --controller-id 2 --controller-directory-id "$d" >/dev/null 2>&1 || true
      fi
      c2_down
    fi
    rm -rf $C2 $V
    mkdir -p $C2 $V/data $V/logs
    ln -s $V/data $C2/data
    ln -s $V/logs $C2/logs
    cat > $C2/controller.properties <<'CONF'
process.roles=controller
node.id=2
listeners=CONTROLLER://localhost:9593
controller.listener.names=CONTROLLER
listener.security.protocol.map=CONTROLLER:PLAINTEXT
controller.quorum.bootstrap.servers=localhost:9093
log.dirs=/var/lib/klab/c2/data
CONF
    id=$(kafka-cluster.sh cluster-id --bootstrap-server localhost:9092 2>/dev/null | sed -n 's/^Cluster ID: //p')
    kafka-storage.sh format --no-initial-controllers -t "$id" -c $C2/controller.properties >/dev/null
  fi
  if ! pgrep -f 'lab/[c]2/controller.properties' >/dev/null; then
    mkdir -p $V/logs
    n0=$(cat $V/logs/server.log 2>/dev/null | wc -l)
    KAFKA_HEAP_OPTS="-Xmx192m -Xms192m" LOG_DIR=$V/logs kafka-server-start.sh -daemon $C2/controller.properties
    timeout 90 sh -c "until tail -n +$((n0 + 1)) $V/logs/server.log 2>/dev/null | grep -q 'Kafka Server started'; do sleep 1; done"
  fi
}
c2_voter_dir() {
  kafka-metadata-quorum.sh --bootstrap-controller $QB describe --status 2>/dev/null | grep '^CurrentVoters:' \
    | grep -o '"id": 2, "directoryId": "[^"]*"' | sed 's/.*"directoryId": "//; s/"$//'
}
c2_observer() {
  c2_up
  d=$(c2_voter_dir)
  if [ -n "$d" ]; then
    kafka-metadata-quorum.sh --bootstrap-controller $QB remove-controller --controller-id 2 --controller-directory-id "$d" >/dev/null 2>&1 || true
  fi
}
c2_voter() {
  c2_up
  i=0
  while [ -z "$(c2_voter_dir)" ] && [ $i -lt 30 ]; do
    kafka-metadata-quorum.sh --command-config $C2/controller.properties --bootstrap-controller $QB add-controller >/dev/null 2>&1 || sleep 2
    i=$((i + 1))
  done
}
c2_down() {
  pkill -f 'lab/[c]2/controller.properties' 2>/dev/null || true
  timeout 60 sh -c 'while pgrep -f "lab/[c]2/controller.properties" >/dev/null; do sleep 1; done' || pkill -KILL -f 'lab/[c]2/controller.properties' || true
}
