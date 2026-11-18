# Helpers for task setups in stream-processing-landscape. All are safe to run twice.
# stop_app CLASS ends every Streams program started from ~/lab/streams/out with that main class
#   (its arguments may follow) and waits until it is gone.
# drop_topic NAME deletes a topic, if it exists, and waits until it is gone from the list.
# fresh_topic NAME PARTITIONS [--config k=v ...] deletes and recreates a topic and waits until every
#   partition answers.
# drop_app APP_ID forgets a Streams application: its group (classic or streams), its internal
#   topics (APP_ID-...-changelog and APP_ID-...-repartition) and its local state under
#   ~/lab/streams/state.
# wait_end_offset TOPIC N waits until the end offsets of all of TOPIC's partitions add up to N.
kbin=/opt/kafka/bin
b=localhost:9092
stop_app() {
  pkill -f "[l]ab/streams/out $1( |\$)" 2>/dev/null || true
  n=0
  while pgrep -f "[l]ab/streams/out $1( |\$)" >/dev/null 2>&1; do
    n=$((n+1)); [ "$n" -ge 60 ] && break
    sleep 1
  done
  pkill -9 -f "[l]ab/streams/out $1( |\$)" 2>/dev/null || true
}
drop_topic() {
  $kbin/kafka-topics.sh --bootstrap-server $b --delete --if-exists --topic "$1" >/dev/null 2>&1 || true
  n=0
  while $kbin/kafka-topics.sh --bootstrap-server $b --list 2>/dev/null | grep -qxF "$1"; do
    n=$((n+1)); [ "$n" -ge 30 ] && break
    sleep 1
  done
}
fresh_topic() {
  t=$1; p=$2; shift 2
  drop_topic "$t"
  $kbin/kafka-topics.sh --bootstrap-server $b --create --if-not-exists --topic "$t" --partitions "$p" "$@" >/dev/null 2>&1 || true
  n=0
  while [ "$($kbin/kafka-get-offsets.sh --bootstrap-server $b --topic "$t" 2>/dev/null | grep -c "^$t:")" != "$p" ]; do
    n=$((n+1)); [ "$n" -ge 30 ] && break
    sleep 1
  done
}
drop_app() {
  $kbin/kafka-consumer-groups.sh --bootstrap-server $b --delete --group "$1" >/dev/null 2>&1 || true
  $kbin/kafka-streams-groups.sh --bootstrap-server $b --delete --group "$1" >/dev/null 2>&1 || true
  for it in $($kbin/kafka-topics.sh --bootstrap-server $b --list 2>/dev/null | grep -E "^$1-.*-(changelog|repartition)\$"); do
    drop_topic "$it"
  done
  rm -rf "/home/learner/lab/streams/state/$1"
}
wait_end_offset() {
  n=0
  until [ "$($kbin/kafka-get-offsets.sh --bootstrap-server $b --topic "$1" 2>/dev/null | awk -F: '{s += $3} END {print s + 0}')" = "$2" ]; do
    n=$((n+1)); [ "$n" -ge 90 ] && break
    sleep 1
  done
}
