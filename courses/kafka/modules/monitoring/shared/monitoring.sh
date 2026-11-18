# Helpers for this module's task setups. Each is safe to run twice.
#   jmx_on              restart the node with remote JMX on port 9999 unless it has it already, then wait
#                       until the broker answers on 9092 and JMX answers on 9999
#   fresh_topic NAME N  delete NAME, wait until it is gone, create it with N partitions, wait until
#                       every partition answers
#   drop_group NAME     delete a consumer group's offsets, if it has any
# The node's pattern is written with [.] so that pgrep and pkill do not match this script's own text.
kbin=/opt/kafka/bin
J=service:jmx:rmi:///jndi/rmi://localhost:9999/jmxrmi
NODE='kafka[.]Kafka /etc/kafka/server.properties'
jmx_up() {
  $kbin/kafka-jmx.sh --jmx-url $J --object-name kafka.controller:type=KafkaController,name=ActiveControllerCount \
    --attributes Value --one-time true 2>/dev/null | tail -1 | grep -q ',1$'
}
jmx_on() {
  pid=$(pgrep -f "$NODE" | head -1)
  if [ -z "$pid" ] || ! ps -o args= -p "$pid" | grep -q 'jmxremote[.]port=9999'; then
    pkill -f "$NODE" 2>/dev/null || true
    n=0
    while pgrep -f "$NODE" >/dev/null && [ $n -lt 60 ]; do n=$((n+1)); sleep 1; done
    env LOG_DIR=/var/log/kafka KAFKA_HEAP_OPTS='-Xmx256m -Xms256m' JMX_PORT=9999 \
      $kbin/kafka-server-start.sh -daemon /etc/kafka/server.properties
  fi
  n=0
  until $kbin/kafka-topics.sh --bootstrap-server localhost:9092 --list >/dev/null 2>&1 || [ $n -ge 90 ]; do
    n=$((n+1)); sleep 1
  done
  n=0
  until jmx_up || [ $n -ge 10 ]; do n=$((n+1)); sleep 1; done
}
fresh_topic() {
  $kbin/kafka-topics.sh --bootstrap-server localhost:9092 --delete --if-exists --topic "$1" >/dev/null 2>&1 || true
  n=0
  while $kbin/kafka-topics.sh --bootstrap-server localhost:9092 --list 2>/dev/null | grep -qx "$1" && [ $n -lt 30 ]; do
    n=$((n+1)); sleep 1
  done
  $kbin/kafka-topics.sh --bootstrap-server localhost:9092 --create --if-not-exists --topic "$1" --partitions "$2" >/dev/null 2>&1 || true
  n=0
  while [ "$($kbin/kafka-get-offsets.sh --bootstrap-server localhost:9092 --topic "$1" 2>/dev/null | grep -c "^$1:")" != "$2" ] && [ $n -lt 30 ]; do
    n=$((n+1)); sleep 1
  done
}
drop_group() {
  n=0
  until $kbin/kafka-consumer-groups.sh --bootstrap-server localhost:9092 --delete --group "$1" 2>&1 | grep -qE 'successful|does not exist|GroupIdNotFound' || [ $n -ge 30 ]; do
    n=$((n+1)); sleep 1
  done
}
