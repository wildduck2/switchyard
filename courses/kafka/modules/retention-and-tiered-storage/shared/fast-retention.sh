# The lab's node checks retention every 5 seconds instead of every 5 minutes. The setting is
# read-only, so the node is stopped, the line written to its config and the node started again.
# Run twice, it finds the line and only makes sure the node runs. The sandbox reset restores the config.
p=/etc/kafka/server.properties
if ! grep -qx 'log.retention.check.interval.ms=5000' $p; then
  kafka-server-stop.sh --node-id=1 >/dev/null 2>&1 || true
  timeout 60 sh -c 'while pgrep -f "kafka[.]Kafka /etc/kafka/server.properties" >/dev/null; do sleep 1; done'
  sed -i '/^log\.retention\.check\.interval\.ms=/d' $p
  echo 'log.retention.check.interval.ms=5000' >> $p
fi
/usr/local/lib/sandbox/start.d/kafka
