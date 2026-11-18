# Helpers for task setups in choosing-a-platform. All are safe to run twice.
#   lab_dir                 make ~/lab/choosing and empty it
#   install_amqp            write the AMQP client of rabbitmq-compared to ~/lab/choosing/amqp.py
#   stop_clients            end every console consumer, console share consumer, kcat and amqp.py still running
#   drop_queues NAME...     delete RabbitMQ queues, if they exist
#   drop_exchanges NAME...  delete RabbitMQ exchanges, if they exist
#   fresh_topic NAME P [--config K=V ...]
#                           delete a Kafka topic, wait (at most 30 s) until it is gone, create it with P
#                           partitions and any further options, wait (at most 30 s) until it answers
#   drop_topic NAME         delete a Kafka topic and wait (at most 30 s) until it is gone
#   drop_group NAME         delete a Kafka consumer or share group, if it exists and is empty
kbin=/opt/kafka/bin
lab_dir() {
  mkdir -p /home/learner/lab/choosing
  rm -rf /home/learner/lab/choosing/* 2>/dev/null || true
}
install_amqp() {
  mkdir -p /home/learner/lab/choosing
  cat > /home/learner/lab/choosing/amqp.py <<'EOF'
@include amqp.py
EOF
}
stop_clients() {
  pkill -f '[C]onsoleConsumer|[C]onsoleShareConsumer|^kcat |[p]ython3 .*amqp[.]py consume' 2>/dev/null || true
  n=0
  while pgrep -f '[C]onsoleConsumer|[C]onsoleShareConsumer|^kcat |[p]ython3 .*amqp[.]py consume' >/dev/null 2>&1 && [ "$n" -lt 30 ]; do
    n=$((n+1)); sleep 1
  done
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
drop_topic() {
  $kbin/kafka-topics.sh --bootstrap-server localhost:9092 --delete --if-exists --topic "$1" >/dev/null 2>&1 || true
  n=0
  while $kbin/kafka-topics.sh --bootstrap-server localhost:9092 --list 2>/dev/null | grep -qxF "$1" && [ "$n" -lt 30 ]; do
    n=$((n+1)); sleep 1
  done
}
fresh_topic() {
  t=$1; p=$2; shift 2
  drop_topic "$t"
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
