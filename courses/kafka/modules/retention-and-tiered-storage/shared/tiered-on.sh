# Tiered storage on for the lab's node, with Kafka's LocalTieredStorage (a test plugin from the
# kafka-storage test-fixtures jar the kafka add-on puts in /opt/kafka/libs-test) keeping the
# "remote" tier in /var/lib/klab/remote. remote.log.storage.system.enable is read-only, so the node
# is stopped, the settings are written to its config and it is started again.
# Set jmx=9999 on a line before the include to have the node open remote JMX on that port too.
# Safe to run twice: when the running node already has tiering and the lab's one-second retention
# check and RLM tasks (and JMX, if asked for), nothing changes. Every wait gives up after 60 tries.
# The sandbox reset restores the config and empties /var/lib/klab. The node's pattern is written
# with [.] so that pgrep never matches this script's own text.
p=/etc/kafka/server.properties
node='kafka[.]Kafka /etc/kafka/server.properties'
want=1
cfg=""
pgrep -f "$node" >/dev/null && cfg=$(kafka-configs.sh --bootstrap-server localhost:9092 --entity-type brokers \
  --entity-name 1 --describe --all 2>/dev/null)
if echo "$cfg" | grep -q '^ *remote[.]log[.]storage[.]system[.]enable=true ' \
    && echo "$cfg" | grep -q '^ *remote[.]log[.]manager[.]task[.]interval[.]ms=1000 ' \
    && echo "$cfg" | grep -q '^ *log[.]retention[.]check[.]interval[.]ms=1000 '; then
  want=0
  if [ -n "${jmx:-}" ]; then
    pid=$(pgrep -f "$node" | head -1)
    ps -o args= -p "$pid" 2>/dev/null | grep -q "jmxremote[.]port=$jmx" || want=1
  fi
fi
if [ $want = 1 ]; then
  kafka-server-stop.sh --node-id=1 >/dev/null 2>&1 || true
  w=0; until ! pgrep -f "$node" >/dev/null || [ $w -ge 60 ]; do w=$((w+1)); sleep 1; done
  pkill -KILL -f "$node" 2>/dev/null || true
  # earlier copies of these settings go first, so the file holds each line once
  sed -i -e '/^remote[.]log[.]/d' -e '/^rsm[.]config[.]/d' -e '/^rlmm[.]config[.]/d' \
    -e '/^log[.]retention[.]check[.]interval[.]ms=/d' $p
  printf '%s\n' \
    'remote.log.storage.system.enable=true' \
    'remote.log.metadata.manager.listener.name=PLAINTEXT' \
    'remote.log.storage.manager.class.name=org.apache.kafka.server.log.remote.storage.LocalTieredStorage' \
    'remote.log.storage.manager.class.path=/opt/kafka/libs-test/*' \
    'remote.log.storage.manager.impl.prefix=rsm.config.' \
    'remote.log.metadata.manager.impl.prefix=rlmm.config.' \
    'rsm.config.dir=/var/lib/klab/remote' \
    'rlmm.config.remote.log.metadata.topic.replication.factor=1' \
    'rlmm.config.remote.log.metadata.topic.min.isr=1' \
    'log.retention.check.interval.ms=1000' \
    'remote.log.manager.task.interval.ms=1000' >> $p
  mkdir -p /var/lib/klab/remote
  if [ -n "${jmx:-}" ]; then
    JMX_PORT=$jmx /usr/local/lib/sandbox/start.d/kafka
  else
    /usr/local/lib/sandbox/start.d/kafka
  fi
fi
mkdir -p /var/lib/klab/remote
# the metadata manager creates its topic once the node is up; tiered topics need it
w=0
until kafka-topics.sh --bootstrap-server localhost:9092 --list 2>/dev/null | grep -qx __remote_log_metadata || [ $w -ge 60 ]; do
  w=$((w+1)); sleep 1
done
if [ -n "${jmx:-}" ]; then
  w=0
  until kafka-jmx.sh --jmx-url "service:jmx:rmi:///jndi/rmi://localhost:$jmx/jmxrmi" \
      --object-name kafka.controller:type=KafkaController,name=ActiveControllerCount --attributes Value \
      --one-time true 2>/dev/null | tail -1 | grep -q ',1$' || [ $w -ge 60 ]; do
    w=$((w+1)); sleep 1
  done
fi
