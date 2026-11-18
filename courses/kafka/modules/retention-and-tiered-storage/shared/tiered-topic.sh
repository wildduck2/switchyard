# A tiered topic made fresh, with data already in the remote tier: deleted if it exists and gone from
# the list, created again with one partition, 1 MiB segments, one second of local retention and the
# extra --create options in $opts, then the record $first at offset 0 and 3000 records of 1000 bytes,
# and a wait until the broker's disk no longer starts at offset 0, so offset 0 is served from the
# remote tier. Set t, first and opts on the lines before the include, after shared/tiered-on.sh.
# Every wait gives up after 60 tries. Run twice, it leaves the same topic.
kafka-topics.sh --bootstrap-server localhost:9092 --delete --if-exists --topic "$t" >/dev/null 2>&1
w=0
until ! kafka-topics.sh --bootstrap-server localhost:9092 --list 2>/dev/null | grep -qx "$t" || [ $w -ge 60 ]; do
  w=$((w+1)); sleep 1
done
kafka-topics.sh --bootstrap-server localhost:9092 --create --topic "$t" --partitions 1 \
  --config remote.storage.enable=true --config local.retention.ms=1000 --config segment.bytes=1048576 \
  --config file.delete.delay.ms=1000 $opts >/dev/null
echo "$first" | kcat -b localhost:9092 -P -t "$t"
kafka-producer-perf-test.sh --bootstrap-server localhost:9092 --topic "$t" --num-records 3000 --record-size 1000 \
  --throughput -1 >/dev/null 2>&1
w=0
until kafka-get-offsets.sh --bootstrap-server localhost:9092 --topic "$t" --time earliest-local 2>/dev/null | grep -qv ':0$' || [ $w -ge 60 ]; do
  w=$((w+1)); sleep 1
done
