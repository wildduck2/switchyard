# Helpers for task setups in rebalancing. All are safe to run twice.
# stop_consumers ends every console consumer still running, so no group has live members.
# fresh_topic NAME PARTITIONS deletes and recreates a topic and waits until every partition answers.
# drop_group NAME deletes a group's committed offsets and membership, if it has any.
# client_log writes ~/lab/rebalancing/client-log4j2.yaml, the logging config that shows a
# consumer's group messages (the lessons pass it with KAFKA_LOG4J_OPTS).
kbin=/opt/kafka/bin
stop_consumers() {
  pkill -f '[C]onsoleConsumer' 2>/dev/null || true
  n=0
  while pgrep -f '[C]onsoleConsumer' >/dev/null 2>&1; do
    n=$((n+1)); [ "$n" -ge 30 ] && break
    sleep 1
  done
}
fresh_topic() {
  $kbin/kafka-topics.sh --bootstrap-server localhost:9092 --delete --if-exists --topic "$1" >/dev/null 2>&1 || true
  n=0
  while $kbin/kafka-topics.sh --bootstrap-server localhost:9092 --list 2>/dev/null | grep -qx "$1"; do
    n=$((n+1)); [ "$n" -ge 30 ] && break
    sleep 1
  done
  $kbin/kafka-topics.sh --bootstrap-server localhost:9092 --create --if-not-exists --topic "$1" --partitions "$2" >/dev/null 2>&1 || true
  n=0
  while [ "$($kbin/kafka-get-offsets.sh --bootstrap-server localhost:9092 --topic "$1" 2>/dev/null | grep -c "^$1:")" != "$2" ]; do
    n=$((n+1)); [ "$n" -ge 30 ] && break
    sleep 1
  done
}
drop_group() {
  n=0
  until $kbin/kafka-consumer-groups.sh --bootstrap-server localhost:9092 --delete --group "$1" 2>&1 | grep -qE 'successful|does not exist|GroupIdNotFound'; do
    n=$((n+1)); [ "$n" -ge 30 ] && break
    sleep 1
  done
}
client_log() {
  mkdir -p /home/learner/lab/rebalancing
  cat > /home/learner/lab/rebalancing/client-log4j2.yaml <<'YAML'
Configuration:
  Appenders:
    Console:
      name: STDERR
      target: SYSTEM_ERR
      PatternLayout:
        pattern: "[%d{HH:mm:ss.SSS}] %p %m%n"
  Loggers:
    Logger:
      - name: org.apache.kafka.clients.consumer.internals
        level: INFO
    Root:
      level: WARN
      AppenderRef:
        - ref: STDERR
YAML
}
