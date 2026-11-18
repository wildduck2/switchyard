# The three-node cluster for the quorum tasks. cluster_up stops this module's node 2 if it runs,
# starts klab's cluster unless one runs, then starts any node a lesson left stopped. QC lists the
# three controller ports, so a tool reaches the quorum whichever node is down. leader prints the
# id of the quorum's leader, or nothing while there is none. All are safe to run twice.
QC=localhost:9093,localhost:9193,localhost:9293
cluster_up() {
  pkill -f 'lab/[c]2/controller.properties' 2>/dev/null || true
  timeout 60 sh -c 'while pgrep -f "lab/[c]2/controller.properties" >/dev/null; do sleep 1; done' || true
  klab status | grep -q '^cluster node' || klab cluster >/dev/null
  for n in 1 2 3; do
    klab status | grep -q "^cluster node $n:" || klab start "$n" >/dev/null
  done
}
leader() {
  kafka-metadata-quorum.sh --bootstrap-controller $QC describe --status 2>/dev/null | awk '/^LeaderId:/ {print $2}'
}
