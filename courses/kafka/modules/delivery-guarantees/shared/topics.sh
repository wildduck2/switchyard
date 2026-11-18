# Helpers for task setups on the default node. fresh_topic NAME [kafka-topics.sh options] deletes
# the topic, waits until the node no longer lists it, creates it again with the options, and waits
# until its partition answers. Safe to run twice.
B1=localhost:9092
fresh_topic() {
  t=$1; shift
  kafka-topics.sh --bootstrap-server $B1 --delete --if-exists --topic "$t" >/dev/null 2>&1 || true
  n=0
  while [ "$n" -lt 30 ] && kafka-topics.sh --bootstrap-server $B1 --list 2>/dev/null | grep -qx "$t"; do
    n=$((n + 1)); sleep 1
  done
  kafka-topics.sh --bootstrap-server $B1 --create --if-not-exists --topic "$t" "$@" >/dev/null 2>&1 || true
  n=0
  while [ "$n" -lt 30 ] && ! kafka-get-offsets.sh --bootstrap-server $B1 --topic "$t" 2>/dev/null | grep -q "^$t:0:"; do
    n=$((n + 1)); sleep 1
  done
}
mkdir -p /home/learner/lab/delivery
