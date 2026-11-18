# Helpers for task setups in event-driven-patterns. All are safe to run twice.
# fresh_topic NAME PARTITIONS [--config K=V ...] deletes a topic if it exists, waits until it
#   is gone, creates it again with the given options and waits until every partition answers.
# labdir NAME makes ~/lab/NAME and empties it.
# stop_programs ends the lesson's node programs (matched at the start of the command line, so
#   the setup's own shell never matches).
# drop_group NAME deletes a group's offsets and membership, waiting while it has members.
kbin=/opt/kafka/bin
fresh_topic() {
  t=$1; p=$2; shift 2
  $kbin/kafka-topics.sh --bootstrap-server localhost:9092 --delete --if-exists --topic "$t" >/dev/null 2>&1 || true
  n=0
  while $kbin/kafka-topics.sh --bootstrap-server localhost:9092 --list 2>/dev/null | grep -qxF "$t"; do
    n=$((n+1)); [ "$n" -ge 30 ] && break
    sleep 1
  done
  $kbin/kafka-topics.sh --bootstrap-server localhost:9092 --create --if-not-exists --topic "$t" --partitions "$p" "$@" >/dev/null 2>&1 || true
  n=0
  while [ "$($kbin/kafka-get-offsets.sh --bootstrap-server localhost:9092 --topic "$t" 2>/dev/null | grep -c "^$t:")" != "$p" ]; do
    n=$((n+1)); [ "$n" -ge 30 ] && break
    sleep 1
  done
}
labdir() {
  mkdir -p "/home/learner/lab/$1"
  rm -rf "/home/learner/lab/$1"/* "/home/learner/lab/$1"/.[!.]* 2>/dev/null || true
}
stop_programs() {
  pkill -f '^node .*[.]mts' 2>/dev/null || true
  n=0
  while pgrep -f '^node .*[.]mts' >/dev/null 2>&1; do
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
