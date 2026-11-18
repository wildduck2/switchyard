KAFKA_HEAP_OPTS="-Xmx192m -Xms192m" LOG_DIR=/var/lib/klab/n7/logs kafka-server-start.sh -daemon /home/learner/lab/n7/server.properties
timeout 90 sh -c 'until grep -q "Kafka Server started" /var/lib/klab/n7/logs/server.log 2>/dev/null; do sleep 1; done'
kafka-server-stop.sh --node-id=7 >/dev/null
timeout 60 sh -c 'while pgrep -f "kafka[.]Kafka [^ ]*lab/[n]7/server[.]properties" >/dev/null; do sleep 1; done'
