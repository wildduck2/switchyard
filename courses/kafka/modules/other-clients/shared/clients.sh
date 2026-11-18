# Helpers for task setups in other-clients. All are safe to run twice.
# fresh_topic NAME PARTITIONS [--config k=v ...] deletes and recreates a topic and waits until
#   every partition answers.
# drop_topic NAME deletes a topic, if it exists, and waits until it is gone from the list.
# drop_group NAME deletes a consumer group (classic or consumer type), if it exists.
# stop_java CLASS ends every program started from ~/lab/clients/out with that main class and
#   waits until it is gone.
# wait_end_offset TOPIC N waits until the end offsets of all of TOPIC's partitions add up to N.
# Every wait gives up after 30 tries (60 in wait_end_offset), so a missing state cannot hang a setup.
kbin=/opt/kafka/bin
b=localhost:9092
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
drop_group() {
  $kbin/kafka-consumer-groups.sh --bootstrap-server $b --delete --group "$1" >/dev/null 2>&1 || true
}
stop_java() {
  pkill -f "[l]ab/clients/out $1( |\$)" 2>/dev/null || true
  n=0
  while pgrep -f "[l]ab/clients/out $1( |\$)" >/dev/null 2>&1; do
    n=$((n+1)); [ "$n" -ge 30 ] && break
    sleep 1
  done
  pkill -9 -f "[l]ab/clients/out $1( |\$)" 2>/dev/null || true
}
wait_end_offset() {
  n=0
  until [ "$($kbin/kafka-get-offsets.sh --bootstrap-server $b --topic "$1" 2>/dev/null | awk -F: '{s += $3} END {print s + 0}')" = "$2" ]; do
    n=$((n+1)); [ "$n" -ge 60 ] && break
    sleep 1
  done
}
