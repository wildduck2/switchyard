# Recreate topic $t with options $opts, so a task starts from the same empty topic every time.
kafka-topics.sh --bootstrap-server localhost:9092 --delete --topic "$t" >/dev/null 2>&1 || true
i=0
while kafka-topics.sh --bootstrap-server localhost:9092 --list 2>/dev/null | grep -qx "$t" && [ $i -lt 30 ]; do i=$((i + 1)); sleep 1; done
kafka-topics.sh --bootstrap-server localhost:9092 --create --topic "$t" $opts >/dev/null
