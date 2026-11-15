# Helpers for task setups. reset_topic deletes a topic and waits until the cluster no longer
# lists it; make_topic creates one and waits until every partition has a leader that answers.
# Both are safe to run twice.
kbin=/opt/kafka/bin
reset_topic() {
  $kbin/kafka-topics.sh --bootstrap-server localhost:9092 --delete --if-exists --topic "$1" >/dev/null 2>&1 || true
  i=0
  while [ "$i" -lt 30 ] && $kbin/kafka-topics.sh --bootstrap-server localhost:9092 --list 2>/dev/null | grep -qx "$1"; do
    i=$((i + 1))
    sleep 1
  done
}
make_topic() {
  $kbin/kafka-topics.sh --bootstrap-server localhost:9092 --create --if-not-exists --topic "$1" --partitions "$2" >/dev/null 2>&1 || true
  i=0
  while [ "$i" -lt 30 ] && [ "$($kbin/kafka-get-offsets.sh --bootstrap-server localhost:9092 --topic "$1" 2>/dev/null | grep -c "^$1:")" != "$2" ]; do
    i=$((i + 1))
    sleep 1
  done
}
