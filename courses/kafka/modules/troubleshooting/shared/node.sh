# Helpers for this module's single-node task setups. Every one is safe to run twice.
#   default_node          stop a klab cluster if one runs, so the course's node is back on localhost:9092
#   node_restart          restart the course's node cleanly, so it reads /etc/kafka/server.properties again
#   fresh_topic NAME P [OPTS...]  delete and recreate a topic with P partitions and any kafka-topics.sh
#                         options, and wait until every partition answers
#   drop_group NAME       delete a consumer group's committed offsets, if it has any
#   labdir DIR            make /home/learner/lab/DIR (the reset leaves ~/lab empty)
p=/etc/kafka/server.properties
default_node() {
  klab status | grep -q '^cluster node' && klab stop >/dev/null
  /usr/local/lib/sandbox/start.d/kafka
}
node_restart() {
  kafka-server-stop.sh --node-id=1 >/dev/null 2>&1 || true
  i=0
  while pgrep -f 'kafka[.]Kafka /etc/kafka/server.properties' >/dev/null && [ "$i" -lt 60 ]; do i=$((i + 1)); sleep 1; done
  /usr/local/lib/sandbox/start.d/kafka
}
fresh_topic() {
  t=$1; n=$2; shift 2
  kafka-topics.sh --bootstrap-server localhost:9092 --delete --if-exists --topic "$t" >/dev/null 2>&1 || true
  i=0
  while kafka-topics.sh --bootstrap-server localhost:9092 --list 2>/dev/null | grep -qx "$t" && [ "$i" -lt 30 ]; do
    i=$((i + 1)); sleep 1
  done
  kafka-topics.sh --bootstrap-server localhost:9092 --create --if-not-exists --topic "$t" --partitions "$n" "$@" >/dev/null 2>&1 || true
  i=0
  while [ "$(kafka-get-offsets.sh --bootstrap-server localhost:9092 --topic "$t" 2>/dev/null | grep -c "^$t:")" != "$n" ] && [ "$i" -lt 30 ]; do
    i=$((i + 1)); sleep 1
  done
}
drop_group() {
  i=0
  until kafka-consumer-groups.sh --bootstrap-server localhost:9092 --delete --group "$1" 2>&1 | grep -qE 'successful|does not exist|GroupIdNotFound' || [ "$i" -ge 30 ]; do
    i=$((i + 1)); sleep 1
  done
}
labdir() { mkdir -p "/home/learner/lab/$1"; }
