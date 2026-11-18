# Helpers for task setups in redpanda-compared. All are safe to run twice.
#   labdir DIR             empty and recreate /home/learner/lab/DIR (the reset leaves ~/lab empty)
#   rp_ready               wait (at most 60 s) until Redpanda on localhost:19092 reports healthy
#   ktopic NAME P [OPTS]   delete NAME on Kafka (localhost:9092), wait until it is gone, create it with
#                          P partitions and any further kafka-topics.sh options, wait until it answers
#   rtopic NAME P [OPTS]   the same on Redpanda (localhost:19092), with rpk; OPTS are rpk topic create flags
#   drop_groups NAME...    delete these consumer groups on both brokers, if they exist
#   stop_clients           end every console client, kcat and rpk consume still running
kbin=/opt/kafka/bin
labdir() {
  rm -rf "/home/learner/lab/$1"
  mkdir -p "/home/learner/lab/$1"
}
rp_ready() {
  timeout 60 rpk cluster health --exit-when-healthy >/dev/null 2>&1 || true
}
ktopic() {
  t=$1; p=$2; shift 2
  $kbin/kafka-topics.sh --bootstrap-server localhost:9092 --delete --if-exists --topic "$t" >/dev/null 2>&1 || true
  i=0
  while [ "$i" -lt 30 ] && $kbin/kafka-topics.sh --bootstrap-server localhost:9092 --list 2>/dev/null | grep -qxF "$t"; do
    i=$((i + 1)); sleep 1
  done
  $kbin/kafka-topics.sh --bootstrap-server localhost:9092 --create --if-not-exists --topic "$t" --partitions "$p" "$@" >/dev/null 2>&1 || true
  i=0
  while [ "$i" -lt 30 ] && [ "$($kbin/kafka-get-offsets.sh --bootstrap-server localhost:9092 --topic "$t" 2>/dev/null | grep -c "^$t:")" != "$p" ]; do
    i=$((i + 1)); sleep 1
  done
}
rtopic() {
  t=$1; p=$2; shift 2
  rp_ready
  rpk topic delete "$t" >/dev/null 2>&1 || true
  i=0
  while [ "$i" -lt 30 ] && rpk topic list 2>/dev/null | awk 'NR > 1 {print $1}' | grep -qxF "$t"; do
    i=$((i + 1)); sleep 1
  done
  rpk topic create "$t" -p "$p" "$@" >/dev/null 2>&1 || true
  i=0
  while [ "$i" -lt 30 ] && [ "$($kbin/kafka-get-offsets.sh --bootstrap-server localhost:19092 --topic "$t" 2>/dev/null | grep -c "^$t:")" != "$p" ]; do
    i=$((i + 1)); sleep 1
  done
}
drop_groups() {
  for g in "$@"; do
    $kbin/kafka-consumer-groups.sh --bootstrap-server localhost:9092 --delete --group "$g" >/dev/null 2>&1 || true
    rpk group delete "$g" >/dev/null 2>&1 || true
  done
}
stop_clients() {
  pkill -f '[C]onsoleConsumer|[C]onsoleProducer|[P]roducerPerformance|^kcat |^rpk topic consume' 2>/dev/null || true
  i=0
  while [ "$i" -lt 30 ] && pgrep -f '[C]onsoleConsumer|[C]onsoleProducer|[P]roducerPerformance|^kcat |^rpk topic consume' >/dev/null 2>&1; do
    i=$((i + 1)); sleep 1
  done
}
