# Helpers for task setups in node-clients. All are safe to run twice.
# stop_programs ends every node program still running from a lesson (matched at the start of
#   the command line, so the setup's own shell never matches).
# fresh_topic NAME PARTITIONS deletes and recreates a topic and waits until every partition answers.
# delete_topic NAME deletes a topic, if it exists, and waits until it is gone.
# drop_group NAME deletes a group's offsets and membership, waiting while it still has members.
kbin=/opt/kafka/bin
stop_programs() {
  pkill -f '^node .*[.]mts' 2>/dev/null || true
  n=0
  while pgrep -f '^node .*[.]mts' >/dev/null 2>&1; do
    n=$((n+1)); [ "$n" -ge 30 ] && break
    sleep 1
  done
}
delete_topic() {
  $kbin/kafka-topics.sh --bootstrap-server localhost:9092 --delete --if-exists --topic "$1" >/dev/null 2>&1 || true
  n=0
  while $kbin/kafka-topics.sh --bootstrap-server localhost:9092 --list 2>/dev/null | grep -qx "$1"; do
    n=$((n+1)); [ "$n" -ge 30 ] && break
    sleep 1
  done
}
fresh_topic() {
  delete_topic "$1"
  $kbin/kafka-topics.sh --bootstrap-server localhost:9092 --create --if-not-exists --topic "$1" --partitions "$2" >/dev/null 2>&1 || true
  n=0
  while [ "$($kbin/kafka-get-offsets.sh --bootstrap-server localhost:9092 --topic "$1" 2>/dev/null | grep -c "^$1:")" != "$2" ]; do
    n=$((n+1)); [ "$n" -ge 30 ] && break
    sleep 1
  done
}
drop_group() {
  n=0
  until $kbin/kafka-consumer-groups.sh --bootstrap-server localhost:9092 --delete --group "$1" 2>&1 | grep -qE 'successful|does not exist|GroupIdNotFound'; do
    n=$((n+1)); [ "$n" -ge 60 ] && break
    sleep 1
  done
}
