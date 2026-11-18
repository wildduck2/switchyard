# Helpers for task setups in consumer-patterns. All are safe to run twice.
# stop_consumers ends every console consumer still running, so no group has live members.
# fresh_topic NAME PARTITIONS deletes and recreates a topic and waits until every partition answers.
# drop_group NAME deletes a group's committed offsets and membership, if it has any.
# set_offset GROUP TOPIC[:PARTITION] OFFSET commits OFFSET for an inactive group, creating it if needed.
# clean_lab FILE... makes ~/lab/patterns and removes the named files from it.
kbin=/opt/kafka/bin
lab=/home/learner/lab/patterns
stop_consumers() {
  pkill -f '[C]onsoleConsumer' 2>/dev/null || true
  n=0
  while pgrep -f '[C]onsoleConsumer' >/dev/null 2>&1; do
    n=$((n+1)); [ "$n" -ge 30 ] && break
    sleep 1
  done
}
fresh_topic() {
  $kbin/kafka-topics.sh --bootstrap-server localhost:9092 --delete --if-exists --topic "$1" >/dev/null 2>&1 || true
  n=0
  while $kbin/kafka-topics.sh --bootstrap-server localhost:9092 --list 2>/dev/null | grep -qxF "$1"; do
    n=$((n+1)); [ "$n" -ge 30 ] && break
    sleep 1
  done
  $kbin/kafka-topics.sh --bootstrap-server localhost:9092 --create --if-not-exists --topic "$1" --partitions "$2" >/dev/null 2>&1 || true
  n=0
  while [ "$($kbin/kafka-get-offsets.sh --bootstrap-server localhost:9092 --topic "$1" 2>/dev/null | grep -cF "$1:")" != "$2" ]; do
    n=$((n+1)); [ "$n" -ge 30 ] && break
    sleep 1
  done
}
drop_group() {
  n=0
  until $kbin/kafka-consumer-groups.sh --bootstrap-server localhost:9092 --delete --group "$1" 2>&1 | grep -qE 'successful|does not exist|GroupIdNotFound'; do
    n=$((n+1)); [ "$n" -ge 30 ] && break
    sleep 1
  done
}
set_offset() {
  $kbin/kafka-consumer-groups.sh --bootstrap-server localhost:9092 --reset-offsets --group "$1" --topic "$2" --to-offset "$3" --execute >/dev/null 2>&1
}
clean_lab() {
  mkdir -p "$lab"
  for f in "$@"; do rm -f "$lab/$f"; done
}
