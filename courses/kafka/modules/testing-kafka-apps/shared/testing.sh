# Helpers for task setups in testing-kafka-apps. All are safe to run twice.
# drop_topic NAME [BROKER] deletes a topic, if it exists, and waits until it is gone from the list.
# drop_prefix PREFIX [BROKER] deletes every topic whose name starts with PREFIX.
# fresh_topic NAME PARTITIONS [--config k=v ...] deletes and recreates a topic on localhost:9092 and
#   waits until every partition answers.
# drop_group GROUP deletes a consumer group on localhost:9092, if it exists.
# lab_dir DIR empties and recreates /home/learner/lab/DIR, owned by the learner.
kbin=/opt/kafka/bin
b=localhost:9092
drop_topic() {
  bb=${2:-$b}
  $kbin/kafka-topics.sh --bootstrap-server "$bb" --delete --if-exists --topic "$1" >/dev/null 2>&1 || true
  n=0
  while $kbin/kafka-topics.sh --bootstrap-server "$bb" --list 2>/dev/null | grep -qxF "$1"; do
    n=$((n+1)); [ "$n" -ge 30 ] && break
    sleep 1
  done
}
drop_prefix() {
  bb=${2:-$b}
  for t in $($kbin/kafka-topics.sh --bootstrap-server "$bb" --list 2>/dev/null | grep "^$1"); do
    drop_topic "$t" "$bb"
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
lab_dir() {
  rm -rf "/home/learner/lab/$1"
  install -d -o learner -g learner "/home/learner/lab/$1"
}
