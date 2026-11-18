# The lab's node takes a metadata snapshot every 10 seconds instead of every hour. The setting is
# read-only, so the node is stopped, the line written to its config and the node started again.
# Run twice, it finds the line and only makes sure the node runs. The sandbox reset restores the
# config. wait_snapshot NAME waits, for up to 90 s, until the newest snapshot holds the topic NAME.
p=/etc/kafka/server.properties
M=/var/lib/kafka/data/__cluster_metadata-0
if ! grep -qx 'metadata.log.max.snapshot.interval.ms=10000' $p; then
  kafka-server-stop.sh --node-id=1 >/dev/null 2>&1 || true
  timeout 60 sh -c 'while pgrep -f "kafka[.]Kafka /etc/kafka/server.properties" >/dev/null; do sleep 1; done'
  sed -i '/^metadata\.log\.max\.snapshot\.interval\.ms=/d' $p
  echo 'metadata.log.max.snapshot.interval.ms=10000' >> $p
fi
/usr/local/lib/sandbox/start.d/kafka
latest_snapshot() { ls $M | grep -E '^[0-9]{20}-[0-9]{10}[.]checkpoint$' | grep -v '^00000000000000000000-' | tail -1; }
wait_snapshot() {
  i=0
  while [ $i -lt 45 ]; do
    f=$(latest_snapshot)
    if [ -n "$f" ] && kafka-dump-log.sh --cluster-metadata-decoder --files $M/$f 2>/dev/null | grep -q "\"name\":\"$1\""; then
      return 0
    fi
    i=$((i + 1)); sleep 2
  done
  return 1
}
