# Helpers for task setups in kafka-connect. All are safe to run twice.
# stop_hand_workers ends every Connect worker started by hand from ~/lab and waits until it is gone.
# fresh_connect MODE stops everything klab started (and any hand-started worker), then starts klab's
#   Connect in MODE (standalone or distributed) with empty state and waits for its REST API. klab
#   empties the standalone offsets file itself; for distributed mode the state is in klab's three
#   internal topics, so they are dropped first, or connectors from an earlier run would come back.
# drop_topic NAME deletes a topic, if it exists, and waits until it is gone.
# fresh_topic NAME [PARTITIONS] deletes and recreates a topic and waits until every partition answers.
# wait_running NAME waits until a connector and every one of its tasks are RUNNING.
# wait_end_offset TOPIC N waits until partition 0 of TOPIC ends at offset N.
kbin=/opt/kafka/bin
stop_hand_workers() {
  pkill -f '[C]onnectStandalone /home/learner/lab/' 2>/dev/null || true
  pkill -f '[C]onnectDistributed /home/learner/lab/' 2>/dev/null || true
  n=0
  while pgrep -f '[C]onnect(Standalone|Distributed) /home/learner/lab/' >/dev/null 2>&1; do
    n=$((n+1)); [ "$n" -ge 60 ] && break
    sleep 1
  done
}
fresh_connect() {
  stop_hand_workers
  klab stop >/dev/null 2>&1 || true
  if [ "$1" = distributed ]; then
    for t in connect-configs connect-offsets connect-status; do drop_topic "$t"; done
  fi
  klab connect "$1" >/dev/null 2>&1 || true
  n=0
  until curl -fs -o /dev/null http://localhost:8083/connectors; do
    n=$((n+1)); [ "$n" -ge 120 ] && break
    sleep 1
  done
}
drop_topic() {
  $kbin/kafka-topics.sh --bootstrap-server localhost:9092 --delete --if-exists --topic "$1" >/dev/null 2>&1 || true
  n=0
  while $kbin/kafka-topics.sh --bootstrap-server localhost:9092 --list 2>/dev/null | grep -qxF "$1"; do
    n=$((n+1)); [ "$n" -ge 30 ] && break
    sleep 1
  done
}
fresh_topic() {
  t=$1; p=${2:-1}
  drop_topic "$t"
  $kbin/kafka-topics.sh --bootstrap-server localhost:9092 --create --if-not-exists --topic "$t" --partitions "$p" >/dev/null 2>&1 || true
  n=0
  while [ "$($kbin/kafka-get-offsets.sh --bootstrap-server localhost:9092 --topic "$t" 2>/dev/null | grep -cF "$t:")" != "$p" ]; do
    n=$((n+1)); [ "$n" -ge 30 ] && break
    sleep 1
  done
}
wait_running() {
  n=0
  until [ "$(curl -s "http://localhost:8083/connectors/$1/status" 2>/dev/null | jq -r '[.connector.state] + [.tasks[].state] | unique | join(",")' 2>/dev/null)" = RUNNING ]; do
    n=$((n+1)); [ "$n" -ge 60 ] && break
    sleep 1
  done
}
wait_end_offset() {
  n=0
  until [ "$($kbin/kafka-get-offsets.sh --bootstrap-server localhost:9092 --topic "$1" --partitions 0 2>/dev/null | cut -d: -f3)" = "$2" ]; do
    n=$((n+1)); [ "$n" -ge 60 ] && break
    sleep 1
  done
}
