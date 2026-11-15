# Helpers for the producer-errors lesson's scratch node 8, a single combined node of its own on
# localhost:9492 (controller 9493). Config in ~/lab/producer/n8, data and logs in /var/lib/klab/n8.
#   n8_stop            stop node 8 cleanly if it runs, and wait until it is gone
#   n8_build HOST      stop node 8, write its config advertising PLAINTEXT://HOST:9492, format it for a
#                      new cluster and start it, waiting for "Kafka Server started". Safe to run twice.
N8=/home/learner/lab/producer/n8
n8_stop() {
  pkill -f 'kafka[.]Kafka /home/learner/lab/producer/n8/server.properties' 2>/dev/null || true
  i=0
  while pgrep -f 'kafka[.]Kafka /home/learner/lab/producer/n8/server.properties' >/dev/null && [ "$i" -lt 60 ]; do i=$((i + 1)); sleep 1; done
  pkill -9 -f 'kafka[.]Kafka /home/learner/lab/producer/n8/server.properties' 2>/dev/null || true
}
n8_build() {
  n8_stop
  rm -rf /var/lib/klab/n8 "$N8"
  mkdir -p "$N8" /var/lib/klab/n8/logs
  cat > "$N8/server.properties" <<PROPS
process.roles=broker,controller
node.id=8
controller.quorum.bootstrap.servers=localhost:9493
listeners=PLAINTEXT://localhost:9492,CONTROLLER://localhost:9493
advertised.listeners=PLAINTEXT://$1:9492
controller.listener.names=CONTROLLER
listener.security.protocol.map=CONTROLLER:PLAINTEXT,PLAINTEXT:PLAINTEXT
inter.broker.listener.name=PLAINTEXT
log.dirs=/var/lib/klab/n8/data
num.partitions=1
offsets.topic.replication.factor=1
transaction.state.log.replication.factor=1
transaction.state.log.min.isr=1
share.coordinator.state.topic.replication.factor=1
share.coordinator.state.topic.min.isr=1
PROPS
  kafka-storage.sh format --standalone -t "$(kafka-storage.sh random-uuid)" -c "$N8/server.properties" >/dev/null
  LOG_DIR=/var/lib/klab/n8/logs KAFKA_HEAP_OPTS="-Xmx192m -Xms192m" kafka-server-start.sh -daemon "$N8/server.properties"
  i=0
  until grep -q 'Kafka Server started' /var/lib/klab/n8/logs/server.log 2>/dev/null || [ "$i" -ge 90 ]; do i=$((i + 1)); sleep 1; done
}
