# Helpers for task setups in cloud-services-compared. All are safe to run twice.
# stop_clients ends every console consumer, console share consumer and perf test still running.
# labdir NAME makes /home/learner/lab/NAME (and ~/lab), owned by the learner.
# fresh_topic NAME PARTITIONS [--config K=V ...] deletes and recreates a topic and waits until every partition answers.
# drop_topic NAME deletes a topic, if it exists, and waits until it is gone.
# drop_group NAME deletes a consumer group, if it exists and is empty.
# drop_share_group NAME [CONFIG-KEY ...] deletes a share group, if it exists and is empty, then removes the named group configs.
# drop_client_quota NAME removes the produce and fetch quotas of a client-id.
kbin=/opt/kafka/bin
stop_clients() {
  pkill -f '[C]onsoleConsumer' 2>/dev/null || true
  pkill -f '[C]onsoleShareConsumer' 2>/dev/null || true
  pkill -f '[P]roducerPerformance' 2>/dev/null || true
  pkill -f '[C]onsumerPerformance' 2>/dev/null || true
  n=0
  while pgrep -f '[C]onsoleConsumer|[C]onsoleShareConsumer|[P]roducerPerformance|[C]onsumerPerformance' >/dev/null 2>&1; do
    n=$((n+1)); [ "$n" -ge 30 ] && break
    sleep 1
  done
}
labdir() {
  mkdir -p "/home/learner/lab/$1"
  chown -R learner:learner /home/learner/lab 2>/dev/null || true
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
  t=$1; p=$2; shift 2
  drop_topic "$t"
  $kbin/kafka-topics.sh --bootstrap-server localhost:9092 --create --if-not-exists --topic "$t" --partitions "$p" "$@" >/dev/null 2>&1 || true
  n=0
  while [ "$($kbin/kafka-get-offsets.sh --bootstrap-server localhost:9092 --topic "$t" 2>/dev/null | grep -cF "$t:")" != "$p" ]; do
    n=$((n+1)); [ "$n" -ge 30 ] && break
    sleep 1
  done
}
drop_group() {
  $kbin/kafka-consumer-groups.sh --bootstrap-server localhost:9092 --delete --group "$1" >/dev/null 2>&1 || true
}
drop_share_group() {
  g=$1; shift
  n=0
  until $kbin/kafka-share-groups.sh --bootstrap-server localhost:9092 --delete --group "$g" 2>&1 | grep -qE 'successful|not a share group|does not exist'; do
    n=$((n+1)); [ "$n" -ge 60 ] && break
    sleep 1
  done
  for k in "$@"; do
    $kbin/kafka-configs.sh --bootstrap-server localhost:9092 --entity-type groups --entity-name "$g" --alter --delete-config "$k" >/dev/null 2>&1 || true
  done
}
drop_client_quota() {
  for k in producer_byte_rate consumer_byte_rate; do
    $kbin/kafka-configs.sh --bootstrap-server localhost:9092 --entity-type clients --entity-name "$1" --alter --delete-config "$k" >/dev/null 2>&1 || true
  done
}
