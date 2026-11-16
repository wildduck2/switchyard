# Helpers for task setups in pulsar-and-the-rest. All are safe to run twice.
# fresh_topic NAME PARTITIONS [ARGS...] deletes and recreates a Kafka topic and waits until it answers.
# drop_topic NAME deletes a Kafka topic, if it exists, and waits until it is gone.
# drop_group NAME deletes a Kafka consumer or share group, if it exists and is empty.
# stop_consumers ends every console consumer and console share consumer still running.
# lab_dir makes ~/lab/pulsar, owned by the learner.
kbin=/opt/kafka/bin
lab_dir() {
  mkdir -p /home/learner/lab/pulsar
}
drop_topic() {
  $kbin/kafka-topics.sh --bootstrap-server localhost:9092 --delete --if-exists --topic "$1" >/dev/null 2>&1 || true
  n=0
  while $kbin/kafka-topics.sh --bootstrap-server localhost:9092 --list 2>/dev/null | grep -qxF "$1" && [ "$n" -lt 30 ]; do
    n=$((n+1)); sleep 1
  done
}
fresh_topic() {
  t=$1; p=$2; shift 2
  drop_topic "$t"
  $kbin/kafka-topics.sh --bootstrap-server localhost:9092 --create --if-not-exists --topic "$t" --partitions "$p" "$@" >/dev/null 2>&1 || true
  n=0
  while [ "$($kbin/kafka-get-offsets.sh --bootstrap-server localhost:9092 --topic "$t" 2>/dev/null | grep -cF "$t:")" != "$p" ] && [ "$n" -lt 30 ]; do
    n=$((n+1)); sleep 1
  done
}
drop_group() {
  $kbin/kafka-consumer-groups.sh --bootstrap-server localhost:9092 --delete --group "$1" >/dev/null 2>&1 || true
  $kbin/kafka-share-groups.sh --bootstrap-server localhost:9092 --delete --group "$1" >/dev/null 2>&1 || true
}
stop_consumers() {
  pkill -f '[C]onsoleConsumer|[C]onsoleShareConsumer' 2>/dev/null || true
  n=0
  while pgrep -f '[C]onsoleConsumer|[C]onsoleShareConsumer' >/dev/null 2>&1 && [ "$n" -lt 30 ]; do
    n=$((n+1)); sleep 1
  done
}
