# Helpers for the disk lesson's task setups. Every one is safe to run twice.
#   two_dirs     restart the course's node with a second log directory, /var/lib/klab/disk/data2,
#                formatted for the node's cluster, and a 5-second retention check. The directory is made
#                writable first, so a run after a failed directory also brings it back.
# The running node writes in its log directories all the time, and a task's setup must leave ~/lab
# the same when it runs twice, so the tasks' second directory is a real directory outside ~/lab
# (the lesson's own commands use ~/lab/disk/data2). DK holds the tasks' other changing files too.
# The sandbox reset puts /etc/kafka/server.properties back and empties /var/lib/klab before the next lesson.
DK=/var/lib/klab/disk
D2=$DK/data2
two_dirs() {
  mkdir -p "$D2"
  chmod 755 "$D2"
  kafka-server-stop.sh --node-id=1 >/dev/null 2>&1 || true
  i=0
  while pgrep -f 'kafka[.]Kafka /etc/kafka/server.properties' >/dev/null && [ "$i" -lt 60 ]; do i=$((i + 1)); sleep 1; done
  sed -i '/^log\.dirs=/d;/^log\.retention\.check\.interval\.ms=/d' /etc/kafka/server.properties
  printf 'log.dirs=/var/lib/kafka/data,%s\nlog.retention.check.interval.ms=5000\n' "$D2" >> /etc/kafka/server.properties
  [ -f "$D2/meta.properties" ] || kafka-storage.sh format --cluster-id wZqzTJE7VMObpSxohC4XlA \
    --config /etc/kafka/server.properties --ignore-formatted --no-initial-controllers >/dev/null 2>&1 || true
  /usr/local/lib/sandbox/start.d/kafka
}
