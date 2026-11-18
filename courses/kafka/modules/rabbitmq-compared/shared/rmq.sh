# Helpers for task setups in rabbitmq-compared. All are safe to run twice.
# install_amqp writes the module's AMQP client to ~/lab/rabbitmq/amqp.py, as the lessons build it.
# drop_queues NAME... deletes RabbitMQ queues and streams, if they exist.
# drop_exchanges NAME... deletes RabbitMQ exchanges, if they exist.
# wait_ready QUEUE N waits until a queue has N messages ready, by rabbitmqctl's live count.
# fresh_topic NAME PARTITIONS deletes and recreates a Kafka topic and waits until it answers.
# drop_group NAME deletes a Kafka consumer or share group, if it exists and is empty.
# stop_consumers ends every console consumer, console share consumer and amqp.py still running.
kbin=/opt/kafka/bin
install_amqp() {
  mkdir -p /home/learner/lab/rabbitmq
  cat > /home/learner/lab/rabbitmq/amqp.py <<'EOF'
@include amqp.py
EOF
}
drop_queues() {
  for q in "$@"; do
    rabbitmqadmin -q delete queue name="$q" >/dev/null 2>&1 || true
  done
}
drop_exchanges() {
  for x in "$@"; do
    rabbitmqadmin -q delete exchange name="$x" >/dev/null 2>&1 || true
  done
}
wait_ready() {
  n=0
  until [ "$(sudo rabbitmqctl -q list_queues --no-table-headers name messages_ready 2>/dev/null | awk -v q="$1" '$1==q {print $2}')" = "$2" ] || [ "$n" -ge 60 ]; do
    n=$((n+1)); sleep 0.5
  done
}
fresh_topic() {
  t=$1; p=$2; shift 2
  $kbin/kafka-topics.sh --bootstrap-server localhost:9092 --delete --if-exists --topic "$t" >/dev/null 2>&1 || true
  n=0
  while $kbin/kafka-topics.sh --bootstrap-server localhost:9092 --list 2>/dev/null | grep -qxF "$t" && [ "$n" -lt 30 ]; do
    n=$((n+1)); sleep 1
  done
  $kbin/kafka-topics.sh --bootstrap-server localhost:9092 --create --if-not-exists --topic "$t" --partitions "$p" "$@" >/dev/null 2>&1 || true
  n=0
  while [ "$($kbin/kafka-get-offsets.sh --bootstrap-server localhost:9092 --topic "$t" 2>/dev/null | grep -cF "$t:")" != "$p" ] && [ "$n" -lt 30 ]; do
    n=$((n+1)); sleep 1
  done
}
drop_group() {
  $kbin/kafka-consumer-groups.sh --bootstrap-server localhost:9092 --delete --group "$1" >/dev/null 2>&1 || true
  $kbin/kafka-share-groups.sh --bootstrap-server localhost:9092 --delete --group "$1" >/dev/null 2>&1 || true
}
stop_consumers() {
  pkill -f '[C]onsoleConsumer|[C]onsoleShareConsumer|[p]ython3 .*amqp[.]py consume' 2>/dev/null || true
  n=0
  while pgrep -f '[C]onsoleConsumer|[C]onsoleShareConsumer|[p]ython3 .*amqp[.]py consume' >/dev/null 2>&1 && [ "$n" -lt 30 ]; do
    n=$((n+1)); sleep 1
  done
}
