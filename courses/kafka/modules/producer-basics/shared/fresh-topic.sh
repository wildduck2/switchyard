fresh_topic() {
  t=$1; shift
  kafka-topics.sh --bootstrap-server localhost:9092 --delete --if-exists --topic "$t" >/dev/null 2>&1
  n=0
  while kafka-topics.sh --bootstrap-server localhost:9092 --list 2>/dev/null | grep -qx "$t"; do
    n=$((n+1)); [ "$n" -ge 30 ] && break
    sleep 1
  done
  kafka-topics.sh --bootstrap-server localhost:9092 --create --if-not-exists --topic "$t" "$@" >/dev/null 2>&1
}
