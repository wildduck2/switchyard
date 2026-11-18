# Helpers for task setups: delete a topic and wait until the cluster no longer lists it, and
# delete a consumer group if it exists. Both are safe to run when the topic or group is absent.
kbin=/opt/kafka/bin
reset_group() {
  $kbin/kafka-consumer-groups.sh --bootstrap-server localhost:9092 --delete --group "$1" >/dev/null 2>&1 || true
}
reset_topic() {
  $kbin/kafka-topics.sh --bootstrap-server localhost:9092 --delete --if-exists --topic "$1" >/dev/null 2>&1 || true
  i=0
  while [ "$i" -lt 30 ] && $kbin/kafka-topics.sh --bootstrap-server localhost:9092 --list 2>/dev/null | grep -qx "$1"; do
    i=$((i + 1))
    sleep 1
  done
}
