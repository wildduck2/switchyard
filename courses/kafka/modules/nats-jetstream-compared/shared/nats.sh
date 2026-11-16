# Helpers for task setups in nats-jetstream-compared. All are safe to run twice.
# stop_nats_clients ends every NATS subscriber, responder and KV watcher still running, and every console consumer.
# drop_streams NAME... deletes JetStream streams (and their consumers), if they exist.
# drop_kv NAME... deletes KV buckets, if they exist.
# drop_obj NAME... deletes object store buckets, if they exist.
# wait_stream_msgs STREAM N waits until a stream holds N messages.
# fresh_topic NAME PARTITIONS [--config K=V ...] deletes and recreates a Kafka topic and waits until it answers.
# drop_group NAME deletes a Kafka consumer or share group, if it exists and is empty.
# lab_dir makes ~/lab/nats and empties it.
kbin=/opt/kafka/bin
stop_nats_clients() {
  pkill -f '[n]ats (sub|subscribe|reply|kv watch|consumer next)' 2>/dev/null || true
  pkill -f '[C]onsoleConsumer|[C]onsoleShareConsumer' 2>/dev/null || true
  n=0
  while pgrep -f '[n]ats (sub|subscribe|reply|kv watch|consumer next)|[C]onsoleConsumer|[C]onsoleShareConsumer' >/dev/null 2>&1 && [ "$n" -lt 30 ]; do
    n=$((n+1)); sleep 1
  done
}
drop_streams() {
  for s in "$@"; do
    nats stream rm -f "$s" >/dev/null 2>&1 || true
  done
}
drop_kv() {
  for b in "$@"; do
    nats kv rm -f "$b" >/dev/null 2>&1 || true
  done
}
drop_obj() {
  for b in "$@"; do
    nats object rm -f "$b" >/dev/null 2>&1 || true
  done
}
wait_stream_msgs() {
  n=0
  until [ "$(nats stream info "$1" --json 2>/dev/null | python3 -c 'import json,sys; print(json.load(sys.stdin)["state"]["messages"])' 2>/dev/null)" = "$2" ] || [ "$n" -ge 60 ]; do
    n=$((n+1)); sleep 0.5
  done
}
fresh_topic() {
  t=$1; p=$2; shift 2
  $kbin/kafka-topics.sh --bootstrap-server localhost:9092 --delete --if-exists --topic "$t" >/dev/null 2>&1 || true
  n=0
  while $kbin/kafka-topics.sh --bootstrap-server localhost:9092 --list 2>/dev/null | grep -qxF "$t" && [ "$n" -lt 30 ]; do
    n=$((n+1)); sleep 1
  done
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
lab_dir() {
  mkdir -p /home/learner/lab/nats
  rm -rf /home/learner/lab/nats/* 2>/dev/null || true
}
