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
# end offset of partition 0 of a topic (the high watermark)
end_offset() {
  kafka-get-offsets.sh --bootstrap-server localhost:9092 --topic "$1" --partitions 0 2>/dev/null | cut -d: -f3
}
# end_txn TXID: finish whatever transaction an earlier run of the setup left open for TXID,
# before its topic is deleted: a new producer with the ID aborts it in initTransactions(),
# then begins and aborts an empty transaction of its own. Harmless when there is none.
end_txn() {
  txn "$1" none abort 0 >/dev/null 2>&1 || true
}
# build_txn DIR: write the lessons' TxnProducer.java to DIR and compile it into DIR/out,
# only when it is missing or different, so a second run changes nothing
build_txn() {
  mkdir -p "$1"
  cat > "$1/TxnProducer.java.new" <<'EOF'
@include TxnProducer.java
EOF
  if cmp -s "$1/TxnProducer.java.new" "$1/TxnProducer.java" && [ -f "$1/out/TxnProducer.class" ]; then
    rm -f "$1/TxnProducer.java.new"
  else
    mv "$1/TxnProducer.java.new" "$1/TxnProducer.java"
    javac -cp '/opt/kafka/libs/*' -d "$1/out" "$1/TxnProducer.java"
  fi
}
# txn ARGS...: run TxnProducer from a private copy in /tmp/txn-helper, outside ~/lab
txn() {
  build_txn /tmp/txn-helper
  java -Xmx128m -cp "/opt/kafka/libs/*:/tmp/txn-helper/out" TxnProducer "$@"
}
# open_txn TOPIC TXID VALUE...: write the values to TOPIC in a transaction of TXID with a
# 15-minute timeout, then kill the producer with SIGKILL, so the transaction stays open
# (Ongoing), as a crashed application leaves it. Waits up to 90 s for the records.
open_txn() {
  t=$1; id=$2; shift 2
  build_txn /tmp/txn-helper
  o=/tmp/open-txn-$id.out
  java -Xmx128m -Dtxn.timeout.ms=900000 -cp "/opt/kafka/libs/*:/tmp/txn-helper/out" TxnProducer "$id" "$t" hang 900 "$@" > "$o" 2>&1 &
  k=$!
  n=0
  until grep -qx flushed "$o" || [ "$n" -ge 90 ]; do n=$((n+1)); sleep 1; done
  grep -qx flushed "$o" || { echo "open_txn: no flushed line from TxnProducer after 90 s; it printed:" >&2; cat "$o" >&2; }
  kill -9 "$k" 2>/dev/null
  wait "$k" 2>/dev/null
  rm -f "$o"
}
