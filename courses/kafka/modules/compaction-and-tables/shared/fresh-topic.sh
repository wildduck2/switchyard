# A topic made fresh: deleted if it exists, gone from the list, then created again with $opts.
# Set t (the topic) and opts (kafka-topics.sh --create options) on the lines before the include.
kafka-topics.sh --bootstrap-server localhost:9092 --delete --if-exists --topic "$t" >/dev/null 2>&1
timeout 60 sh -c "while kafka-topics.sh --bootstrap-server localhost:9092 --list 2>/dev/null | grep -qx '$t'; do sleep 1; done"
kafka-topics.sh --bootstrap-server localhost:9092 --create --topic "$t" $opts >/dev/null
