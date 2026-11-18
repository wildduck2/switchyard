# Restart the course's node so it reads /etc/kafka/server.properties again. pkill sends SIGTERM,
# so the node shuts down cleanly; the loop waits, for up to 60 s, until its process is gone, and
# start.d starts it again and returns once it answers. Safe to run twice. The sandbox reset puts
# the original file back before the next lesson.
pkill -f 'kafka\.Kafka /etc/kafka/server.properties' 2>/dev/null || true
i=0
while pgrep -f 'kafka\.Kafka /etc/kafka/server.properties' >/dev/null && [ $i -lt 60 ]; do i=$((i + 1)); sleep 1; done
/usr/local/lib/sandbox/start.d/kafka
